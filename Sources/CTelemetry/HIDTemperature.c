#include <IOKit/hidsystem/IOHIDEventSystemClient.h>
#include <IOKit/hidsystem/IOHIDServiceClient.h>
#include <math.h>
#include <stdlib.h>
#include "CTelemetry.h"

// Match Apple's temperature usage and request temperature events only. The event
// accessors are SPI, so leave HID temperatures unavailable if a system omits them.
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef) __attribute__((weak_import));
extern int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef, CFDictionaryRef) __attribute__((weak_import));
extern CFTypeRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef, int64_t, int32_t, int64_t) __attribute__((weak_import));
extern double IOHIDEventGetFloatValue(CFTypeRef, int32_t) __attribute__((weak_import));

enum { apple_usage_page = 0xff00, temperature_usage = 5, temperature_event = 15 };

struct WattHIDTemperatureReader {
    IOHIDEventSystemClientRef client;
    CFDictionaryRef sensors;
};

static CFStringRef copy_sensor_id(IOHIDServiceClientRef service);

WattHIDTemperatureReader *watt_hid_open_temperatures(void) {
    if (!IOHIDEventSystemClientCreate || !IOHIDEventSystemClientSetMatching ||
        !IOHIDServiceClientCopyEvent || !IOHIDEventGetFloatValue) return NULL;

    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!client) return NULL;
    int page = apple_usage_page, usage = temperature_usage;
    const void *keys[] = {CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage")};
    const void *values[] = {CFNumberCreate(NULL, kCFNumberIntType, &page), CFNumberCreate(NULL, kCFNumberIntType, &usage)};
    CFDictionaryRef matching = CFDictionaryCreate(NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    IOHIDEventSystemClientSetMatching(client, matching);
    CFRelease(matching);
    CFRelease(values[0]);
    CFRelease(values[1]);

    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    WattHIDTemperatureReader *reader = services ? calloc(1, sizeof(*reader)) : NULL;
    if (!reader) {
        if (services) CFRelease(services);
        CFRelease(client);
        return NULL;
    }

    CFMutableDictionaryRef sensors = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFIndex count = CFArrayGetCount(services);
    for (CFIndex i = 0; i < count; ++i) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        CFStringRef key = copy_sensor_id(service);
        if (CFDictionaryContainsKey(sensors, key)) {
            CFStringRef unique = CFStringCreateWithFormat(NULL, NULL, CFSTR("%@ · %@"), key, IOHIDServiceClientGetRegistryID(service));
            CFRelease(key);
            key = unique;
        }
        CFDictionarySetValue(sensors, key, service);
        CFRelease(key);
    }
    CFRelease(services);
    reader->client = client;
    reader->sensors = sensors;
    return reader;
}

static CFStringRef copy_sensor_id(IOHIDServiceClientRef service) {
    CFTypeRef product = IOHIDServiceClientCopyProperty(service, CFSTR("Product"));
    CFTypeRef location = IOHIDServiceClientCopyProperty(service, CFSTR("LocationID"));
    int64_t id = 0;
    if (!(location && CFGetTypeID(location) == CFNumberGetTypeID() && CFNumberGetValue(location, kCFNumberSInt64Type, &id) && id)) {
        CFTypeRef registry = IOHIDServiceClientGetRegistryID(service);
        if (registry && CFGetTypeID(registry) == CFNumberGetTypeID()) CFNumberGetValue(registry, kCFNumberSInt64Type, &id);
    }
    CFStringRef name = product && CFGetTypeID(product) == CFStringGetTypeID() ? product : CFSTR("Temperature sensor");
    CFStringRef key = CFStringCreateWithFormat(NULL, NULL, CFSTR("%@ · %llx"), name, (unsigned long long)id);
    if (location) CFRelease(location);
    if (product) CFRelease(product);
    return key;
}

void watt_hid_close_temperatures(WattHIDTemperatureReader *reader) {
    if (!reader) return;
    CFRelease(reader->sensors);
    CFRelease(reader->client);
    free(reader);
}

static void read_sensor(const void *key, const void *service, void *output) {
    CFTypeRef event = IOHIDServiceClientCopyEvent((IOHIDServiceClientRef)service, temperature_event, 0, 0);
    if (!event) return;
    double value = IOHIDEventGetFloatValue(event, temperature_event << 16);
    CFRelease(event);
    if (!isfinite(value) || value <= 0 || value > 125) return;
    CFNumberRef reading = CFNumberCreate(NULL, kCFNumberDoubleType, &value);
    CFDictionarySetValue((CFMutableDictionaryRef)output, key, reading);
    CFRelease(reading);
}

CFDictionaryRef watt_hid_copy_temperatures(WattHIDTemperatureReader *reader) {
    if (!reader) return NULL;
    CFMutableDictionaryRef readings = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionaryApplyFunction(reader->sensors, read_sensor, readings);
    return readings;
}

#include <IOKit/IOKitLib.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "CTelemetry.h"

// AppleSMC's IOKit message layout is shared by Intel and Apple Silicon.
// Field offsets follow Chromium's smc_internal_types_mac.h. Only read commands are used.
typedef struct {
    uint32_t key;
    uint8_t version_and_limits[24];
    uint32_t size;
    uint32_t type;
    uint8_t attributes;
    uint8_t key_info_padding[3];
    uint8_t result;
    uint8_t status;
    uint8_t command;
    uint8_t command_padding;
    uint32_t index;
    uint8_t bytes[32];
} SMCMessage;

_Static_assert(sizeof(SMCMessage) == 80 && offsetof(SMCMessage, index) == 44 && offsetof(SMCMessage, bytes) == 48, "Unexpected SMC ABI");

enum { smc_handle_event = 2, smc_read_key = 5, smc_key_from_index = 8, smc_get_key_info = 9 };
#define SMC_CODE(a, b, c, d) ((uint32_t)(a) << 24 | (uint32_t)(b) << 16 | (uint32_t)(c) << 8 | (uint32_t)(d))

uint32_t watt_smc_open(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return 0;
    io_connect_t connection = IO_OBJECT_NULL;
    kern_return_t result = IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    return result == KERN_SUCCESS ? connection : 0;
}

void watt_smc_close(uint32_t connection) {
    if (connection) IOServiceClose(connection);
}

static int smc_request(uint32_t connection, const SMCMessage *input, SMCMessage *output) {
    size_t size = sizeof(*output);
    kern_return_t result = IOConnectCallStructMethod(connection, smc_handle_event,
        input, sizeof(*input), output, &size);
    return result == KERN_SUCCESS && size == sizeof(*output) && output->result == 0;
}

static int smc_get_key(uint32_t connection, uint32_t code, WattSMCKey *key) {
    SMCMessage input = { .key = code, .command = smc_get_key_info };
    SMCMessage info = {0};
    if (!smc_request(connection, &input, &info) || !info.size || info.size > sizeof(info.bytes)) return 0;
    *key = (WattSMCKey){ .code = code, .type = info.type, .size = info.size };
    return 1;
}

int watt_smc_read_key_numeric(uint32_t connection, WattSMCKey key, double *value) {
    if (!connection || !key.size || key.size > sizeof(((SMCMessage *)0)->bytes)) return 0;
    SMCMessage input = { .key = key.code, .size = key.size, .command = smc_read_key };
    SMCMessage reading = {0};
    return smc_request(connection, &input, &reading) &&
        watt_smc_decode_numeric(key.type, reading.bytes, key.size, value);
}

int watt_smc_read_numeric(uint32_t connection, const char *key, double *value) {
    if (!connection || strlen(key) != 4) return 0;
    WattSMCKey info;
    uint32_t code = SMC_CODE(key[0], key[1], key[2], key[3]);
    return smc_get_key(connection, code, &info) && watt_smc_read_key_numeric(connection, info, value);
}

uint32_t watt_smc_key_count(uint32_t connection) {
    double count;
    return watt_smc_read_numeric(connection, "#KEY", &count) && count >= 1 && count <= UINT32_MAX ? (uint32_t)count : 0;
}

int watt_smc_is_temperature_key(WattSMCKey key) {
    // SMC key metadata specifies an encoding, not a unit. T keys with these encodings
    // follow the temperature convention; Ta on Apple Silicon reports thermal headroom.
    if ((key.code >> 24) != 'T' || (key.code >> 16) == ('T' << 8 | 'a')) return 0;
    return (key.type == SMC_CODE('f', 'l', 't', ' ') && key.size == 4) ||
           (key.type == SMC_CODE('s', 'p', '7', '8') && key.size == 2);
}

int watt_smc_temperature_key_at(uint32_t connection, uint32_t index, WattSMCKey *key) {
    SMCMessage input = { .command = smc_key_from_index, .index = index };
    SMCMessage result = {0};
    return smc_request(connection, &input, &result) && (result.key >> 24) == 'T' &&
        smc_get_key(connection, result.key, key) && watt_smc_is_temperature_key(*key);
}

int watt_smc_decode_numeric(uint32_t type, const uint8_t *bytes, uint32_t size, double *value) {
    if (type == SMC_CODE('u', 'i', '8', ' ') && size == 1) {
        *value = bytes[0];
    } else if (type == SMC_CODE('u', 'i', '3', '2') && size == 4) {
        *value = SMC_CODE(bytes[0], bytes[1], bytes[2], bytes[3]);
    } else if (type == SMC_CODE('f', 'p', 'e', '2') && size == 2) {
        *value = (bytes[0] * 256 + bytes[1]) / 4.0;
    } else if (type == SMC_CODE('s', 'p', '7', '8') && size == 2) {
        *value = ((int8_t)bytes[0] * 256 + bytes[1]) / 256.0;
    } else if (type == SMC_CODE('f', 'l', 't', ' ') && size == 4) {
        uint32_t bits = SMC_CODE(bytes[3], bytes[2], bytes[1], bytes[0]);
        float decoded;
        memcpy(&decoded, &bits, sizeof(decoded));
        if (!isfinite(decoded)) return 0;
        *value = decoded;
    } else {
        return 0;
    }
    return 1;
}

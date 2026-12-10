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
    uint8_t command_padding[5];
    uint8_t bytes[32];
} SMCMessage;

_Static_assert(sizeof(SMCMessage) == 80 && offsetof(SMCMessage, bytes) == 48, "Unexpected SMC ABI");

enum { smc_handle_event = 2, smc_read_key = 5, smc_get_key_info = 9 };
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

int watt_smc_read_numeric(uint32_t connection, const char *key, double *value) {
    if (!connection || strlen(key) != 4) return 0;
    SMCMessage input = { .key = SMC_CODE(key[0], key[1], key[2], key[3]), .command = smc_get_key_info };
    SMCMessage info = {0};
    if (!smc_request(connection, &input, &info) || info.size > sizeof(info.bytes)) return 0;
    input.size = info.size;
    input.command = smc_read_key;
    SMCMessage reading = {0};
    return smc_request(connection, &input, &reading) &&
        watt_smc_decode_numeric(info.type, reading.bytes, info.size, value);
}

int watt_smc_decode_numeric(uint32_t type, const uint8_t *bytes, uint32_t size, double *value) {
    if (type == SMC_CODE('u', 'i', '8', ' ') && size == 1) {
        *value = bytes[0];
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

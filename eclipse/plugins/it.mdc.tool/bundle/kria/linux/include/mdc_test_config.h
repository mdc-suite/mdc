#ifndef MDC_TEST_CONFIG_H
#define MDC_TEST_CONFIG_H
#include <stdint.h>
#include "mdc_config.h"

#define MDC_TEST_DEVICE "/dev/mdc_@ARCH@0"
#define MDC_TEST_CHANNELS 2u
#define MDC_TEST_OUTPUTS 1u
#define MDC_TEST_MODE_COUNT @MODE_COUNT@u
#define MDC_TEST_BUFFER_BYTES MDC_BUFFER_BYTES
#define MDC_TEST_CONTROL_OFFSET 0u
#define MDC_TEST_MODE_SHIFT 24u
#define MDC_TEST_START_BIT 0u

struct mdc_test_port {
    const char *name;
    unsigned channel;
    unsigned direction;
    unsigned token_bits;
    unsigned bytes_per_token;
};

struct mdc_test_mode { unsigned id; const char *name; };

static const struct mdc_test_port mdc_test_ports[MDC_TEST_CHANNELS] = {
    {"@IN@", 0u, 1u, @IN_BITS@u, @IN_BYTES@u},
    {"@OUT@", 1u, 0u, @OUT_BITS@u, @OUT_BYTES@u}
};

static const struct mdc_test_mode mdc_test_modes[MDC_TEST_MODE_COUNT] = {
    @MODE_TABLE@
};

static const unsigned int mdc_test_mode_membership_known[MDC_TEST_MODE_COUNT] = {@KNOWN@};

static const uint32_t mdc_test_mode_active_masks[MDC_TEST_MODE_COUNT] = {@MASK@};

#endif

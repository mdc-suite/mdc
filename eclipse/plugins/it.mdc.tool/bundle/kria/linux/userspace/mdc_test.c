/* SPDX-License-Identifier: MIT */
/* Packed logical tokens in little-endian order. */
#define _POSIX_C_SOURCE 200809L

#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <limits.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "mdc_config.h"
#include "mdc_test_config.h"
#include "mdc_uapi.h"
#include "mdc_user.h"

#ifndef MDC_TEST_DEVICE
#define MDC_TEST_DEVICE "/dev/mdc_@ARCH@0"
#endif

#define MDC_TEST_MAX_SPEC 4096u

enum number_format {
    NUMBER_HEX,
    NUMBER_DECIMAL,
    NUMBER_AUTO
};

struct file_binding {
    const char *input_path;
    const char *output_path;
    const char *expect_path;
    uint32_t explicit_count;
    bool has_explicit_count;
    uint8_t *input_words;
    uint8_t *expected_words;
    uint8_t *output_words;
    size_t input_count;
    size_t expected_count;
    size_t output_count;
};

struct options {
    const char *device;
    const char *mode_text;
    enum number_format format;
    uint32_t timeout_ms, warmup, frames;
    bool describe;
    bool dry_run;
    struct file_binding bindings[MDC_TEST_CHANNELS];
};

static void usage(const char *program)
{
    fprintf(stderr,
        "Usage: %s --mode NAME|ID [options]\n"
        "       %s --describe\n\n"
        "Options:\n"
        "  --input NAME=FILE       input token file (repeat for every input)\n"
        "  --output NAME=FILE      received output file (repeat for every output)\n"
        "  --expect NAME=FILE      required reference output file\n"
        "  --count NAME=N          optional explicit count (must match reference)\n"
        "  --format hex|dec|auto   token format; default is hex ($readmemh)\n"
        "  --timeout-ms N          bounded wait timeout (1..60000, default 10000)\n"
        "  --warmup N              warm-up frames (default 10)\n"
        "  --frames N              measured frames (default 100)\n"
        "  --device PATH           device node (default %s)\n"
        "  --dry-run               parse and validate files without opening hardware\n"
        "  --help                  show this message\n",
        program, program, MDC_TEST_DEVICE);
}

static int parse_u64(const char *text, unsigned base, uint64_t *value)
{
    char *end = NULL;
    unsigned long long parsed;

    if (text == NULL || *text == '\0' || text[0] == '-')
        return -1;
    errno = 0;
    parsed = strtoull(text, &end, base);
    if (errno != 0 || end == text || *end != '\0')
        return -1;
    *value = (uint64_t)parsed;
    return 0;
}

static int parse_u32(const char *text, unsigned base, uint32_t *value)
{
    uint64_t parsed;
    if (parse_u64(text, base, &parsed) != 0 || parsed > UINT32_MAX)
        return -1;
    *value = (uint32_t)parsed;
    return 0;
}

/* Explicit byte representation avoids host endian and integer-width assumptions. */
struct token128 { unsigned char byte[16]; };
static unsigned transport_bytes(unsigned bits) { return bits / 8; }
static int token_fits(const struct token128 *v, unsigned bits) {
    unsigned i;
    if (!bits || bits > 128) return 0;
    for (i=bits; i<128; ++i) if (v->byte[i/8] & (1u << (i%8))) return 0;
    return 1;
}
static void token_hex(char *text, const unsigned char *data, unsigned bits) {
    static const char digits[]="0123456789ABCDEF";
    unsigned n=(bits+3)/4, i;
    for(i=0;i<n;i++) { unsigned nib=n-1-i; unsigned v=(data[nib/2] >> (4*(nib%2))) & 15;
        if(i==0 && bits%4) v &= (1u << (bits%4))-1;
        text[i]=digits[v]; }
    text[n]=0;
}
static int parse_number(const char *text, enum number_format format,
                        struct token128 *value)
{
    char normalized[128];
    size_t n = 0;
    const char *p;
    unsigned base;

    if (text == NULL || *text == '\0' || text[0] == '@')
        return -1;
    for (p = text; *p != '\0'; ++p) {
        if (n + 1 >= sizeof(normalized) || *p == 'z' || *p == 'Z')
            return -1;
        if (*p != '_')
            normalized[n++] = *p;
    }
    normalized[n] = '\0';
    if (n == 0)
        return -1;

    if (format == NUMBER_HEX)
        base = 16;
    else if (format == NUMBER_DECIMAL)
        base = 10;
    else {
        base = 10;
        if (normalized[0] == '0' &&
            (normalized[1] == 'x' || normalized[1] == 'X'))
            base = 16;
        for (p = normalized; *p != '\0'; ++p) {
            if (*p == 'a' || *p == 'b' || *p == 'c' || *p == 'd' ||
                *p == 'e' || *p == 'f' || *p == 'A' || *p == 'B' ||
                *p == 'C' || *p == 'D' || *p == 'E' || *p == 'F') {
                base = 16;
                break;
            }
        }
    }
        memset(value, 0, sizeof(*value));
    p=normalized;
    if (*p=='+') ++p;
    if (base==16 && p[0]=='0' && (p[1]=='x' || p[1]=='X')) p+=2;
    if (!*p) return -1;
    for (; *p; ++p) {
        unsigned digit, carry, i;
        if (*p>='0' && *p<='9') digit=*p-'0';
        else if (*p>='a' && *p<='f') digit=*p-'a'+10;
        else if (*p>='A' && *p<='F') digit=*p-'A'+10;
        else return -1;
        if(digit>=base) return -1;
        carry=digit;
        for(i=0;i<16;i++) { unsigned v=value->byte[i]*base+carry;
            value->byte[i]=(unsigned char)v; carry=v>>8; }
        if(carry) return -1;
    }
    return 0;
}

/* Remove comments and return the next whitespace-delimited token. */
static int next_token(FILE *file, char *token, size_t capacity,
                      unsigned *line_number, unsigned *token_line)
{
    int c;
    size_t length = 0;
    bool in_comment = false;
    bool slash_seen = false;

    for (;;) {
        c = fgetc(file);
        if (c == EOF)
            return 0;
        if (c == '\n') {
            ++*line_number;
            in_comment = false;
            slash_seen = false;
            continue;
        }
        if (in_comment)
            continue;
        if (c == '#') {
            in_comment = true;
            continue;
        }
        if (c == '/') {
            int next = fgetc(file);
            if (next == '/') {
                in_comment = true;
                continue;
            }
            if (next != EOF)
                ungetc(next, file);
            slash_seen = true;
        }
        if (isspace((unsigned char)c)) {
            slash_seen = false;
            continue;
        }
        *token_line = *line_number;
        token[length++] = (char)c;
        break;
    }

    while (length + 1 < capacity) {
        c = fgetc(file);
        if (c == EOF || isspace((unsigned char)c))
            break;
        if (c == '#') {
            in_comment = true;
            break;
        }
        if (c == '/') {
            int next = fgetc(file);
            if (next == '/') {
                in_comment = true;
                break;
            }
            if (next != EOF)
                ungetc(next, file);
        }
        token[length++] = (char)c;
    }
    if (length + 1 >= capacity) {
        fprintf(stderr, "input token is longer than %zu characters\n",
                capacity - 1);
        return -1;
    }
    token[length] = '\0';
    if (c == '\n')
        ++*line_number;
    if (in_comment) {
        while ((c = fgetc(file)) != EOF && c != '\n')
            ;
        if (c == '\n')
            ++*line_number;
    }
    (void)slash_seen;
    return 1;
}



static const struct mdc_test_port *find_port(const char *name)
{
    unsigned i;
    for (i = 0; i < MDC_TEST_CHANNELS; ++i)
        if (strcmp(name, mdc_test_ports[i].name) == 0)
            return &mdc_test_ports[i];
    return NULL;
}

static int split_assignment(const char *assignment, char *name,
                            size_t name_capacity, const char **path)
{
    const char *equals = strchr(assignment, '=');
    size_t length;
    if (equals == NULL || equals == assignment || equals[1] == '\0')
        return -1;
    length = (size_t)(equals - assignment);
    if (length + 1 > name_capacity)
        return -1;
    memcpy(name, assignment, length);
    name[length] = '\0';
    *path = equals + 1;
    return 0;
}

static int bind_path(struct file_binding *bindings, const char *assignment,
                     bool input, bool expected)
{
    char name[128];
    const char *path;
    const struct mdc_test_port *port;
    if (split_assignment(assignment, name, sizeof(name), &path) != 0) {
        fprintf(stderr, "invalid NAME=FILE assignment: %s\n", assignment);
        return -1;
    }
    port = find_port(name);
    if (port == NULL) {
        fprintf(stderr, "unknown port '%s'\n", name);
        return -1;
    }
    if (input && port->direction != MDC_MM2S) {
        fprintf(stderr, "port '%s' is an output, not an input\n", name);
        return -1;
    }
    if (!input && port->direction != MDC_S2MM) {
        fprintf(stderr, "port '%s' is an input, not an output\n", name);
        return -1;
    }
    if (expected) {
        if (bindings[port->channel].expect_path != NULL) {
            fprintf(stderr, "duplicate --expect for port '%s'\n", name);
            return -1;
        }
        bindings[port->channel].expect_path = path;
    } else if (input) {
        if (bindings[port->channel].input_path != NULL) {
            fprintf(stderr, "duplicate --input for port '%s'\n", name);
            return -1;
        }
        bindings[port->channel].input_path = path;
    } else {
        if (bindings[port->channel].output_path != NULL) {
            fprintf(stderr, "duplicate --output for port '%s'\n", name);
            return -1;
        }
        bindings[port->channel].output_path = path;
    }
    return 0;
}

static int bind_count(struct file_binding *bindings, const char *assignment)
{
    char name[128];
    const char *text;
    uint32_t count;
    const struct mdc_test_port *port;
    if (split_assignment(assignment, name, sizeof(name), &text) != 0 ||
        parse_u32(text, 10, &count) != 0 || count == 0u) {
        fprintf(stderr, "invalid output count NAME=N: %s\n", assignment);
        return -1;
    }
    port = find_port(name);
    if (port == NULL || port->direction != MDC_S2MM) {
        fprintf(stderr, "--count requires an output port: %s\n", name);
        return -1;
    }
    if (bindings[port->channel].has_explicit_count) {
        fprintf(stderr, "duplicate --count for port '%s'\n", name);
        return -1;
    }
    bindings[port->channel].has_explicit_count = true;
    bindings[port->channel].explicit_count = count;
    return 0;
}

static int parse_mode(const char *text, uint32_t *mode_id)
{
    unsigned i;
    uint32_t numeric;
    for (i = 0; i < MDC_TEST_MODE_COUNT; ++i) {
        if (strcmp(text, mdc_test_modes[i].name) == 0) {
            *mode_id = mdc_test_modes[i].id;
            return 0;
        }
    }
    if (parse_u32(text, 10, &numeric) != 0 || numeric > 255u)
        return -1;
    for (i = 0; i < MDC_TEST_MODE_COUNT; ++i)
        if (mdc_test_modes[i].id == numeric) {
            *mode_id = numeric;
            return 0;
        }
    return -1;
}

static int mode_index(uint32_t mode_id)
{
    unsigned i;
    for (i = 0; i < MDC_TEST_MODE_COUNT; ++i)
        if (mdc_test_modes[i].id == mode_id)
            return (int)i;
    return -1;
}

static int load_words(const char *filename, enum number_format format,
                      unsigned token_bits, uint8_t **words_out,
                      size_t *count_out)
{
    FILE *file;
    uint8_t *words;
    char token[128];
    unsigned line = 1;
    unsigned token_line = 1;
    size_t count = 0;
    struct token128 value;
    int status;
    unsigned bytes = transport_bytes(token_bits);
    unsigned max_words = MDC_TEST_BUFFER_BYTES / bytes;

    file = fopen(filename, "r");
    if (file == NULL) {
        fprintf(stderr, "%s: %s\n", filename, strerror(errno));
        return -1;
    }
    words = calloc(max_words, bytes);
    if (words == NULL) {
        fprintf(stderr, "cannot allocate token buffer for %s\n", filename);
        fclose(file);
        return -1;
    }
    while ((status = next_token(file, token, sizeof(token), &line,
                                &token_line)) > 0) {
        if (count == max_words) {
            fprintf(stderr, "%s: more than %u tokens; increase the generated "
                    "@ARCH@ capacity\n", filename,
                   max_words);
            free(words);
            fclose(file);
            return -1;
        }
        if (parse_number(token, format, &value) != 0) {
            fprintf(stderr, "%s:%u: invalid %s token '%s'\n", filename,
                    token_line, format == NUMBER_HEX ? "hexadecimal" :
                    format == NUMBER_DECIMAL ? "decimal" : "numeric", token);
            free(words);
            fclose(file);
            return -1;
        }
       if (!token_fits(&value, token_bits)) {
            fprintf(stderr, "%s:%u: token exceeds the %u-bit port width\n", filename, token_line, token_bits);
            free(words);
            fclose(file);
            return -1;
        }
        memcpy(words + count++ * bytes, value.byte, bytes);
    }
    fclose(file);
    if (status < 0 || count == 0u) {
        if (count == 0u)
            fprintf(stderr, "%s: file contains no tokens\n", filename);
        free(words);
        return -1;
    }
    *words_out = words;
    *count_out = count;
    return 0;
}

static int validate_bindings(struct options *options, uint32_t mode_id)
{
    int index = mode_index(mode_id);
    uint32_t active_mask = UINT32_MAX;
    bool membership_known = false;
    unsigned i;

    if (index < 0)
        return -1;
    membership_known = mdc_test_mode_membership_known[index] != 0u;
    if (membership_known)
        active_mask = mdc_test_mode_active_masks[index];

    for (i = 0; i < MDC_TEST_CHANNELS; ++i) {
        const struct mdc_test_port *port = &mdc_test_ports[i];
        struct file_binding *binding = &options->bindings[i];
        bool active = (active_mask & (UINT32_C(1) << i)) != 0u;
        if (!active) {
            if (binding->input_path != NULL || binding->output_path != NULL ||
                binding->expect_path != NULL || binding->has_explicit_count) {
                fprintf(stderr, "port '%s' is inactive for mode %s\n",
                        port->name, mdc_test_modes[index].name);
                return -1;
            }
            continue;
        }
        if (port->direction == MDC_MM2S) {
            if (binding->input_path == NULL) {
                fprintf(stderr, "missing --input %s=FILE for mode %s\n",
                        port->name, mdc_test_modes[index].name);
                return -1;
            }
            if (load_words(binding->input_path, options->format,
                           port->token_bits, &binding->input_words,
                           &binding->input_count) != 0)
                return -1;
        } else {
            if (binding->output_path == NULL) {
                fprintf(stderr, "missing --output %s=FILE for mode %s\n",
                        port->name, mdc_test_modes[index].name);
                return -1;
            }
            if (binding->expect_path != NULL) {
                if (load_words(binding->expect_path, options->format,
                               port->token_bits, &binding->expected_words,
                               &binding->expected_count) != 0)
                    return -1;
            }
            if (binding->has_explicit_count) {
                binding->output_count = binding->explicit_count;
                if (binding->expected_words != NULL &&
                    binding->expected_count != binding->output_count) {
                    fprintf(stderr, "--count for %s (%u) differs from "
                            "reference length (%zu)\n", port->name,
                            binding->explicit_count, binding->expected_count);
                    return -1;
                }
            } else if (binding->expected_words != NULL) {
                binding->output_count = binding->expected_count;
            } else {
                fprintf(stderr, "output %s requires --count or --expect\n",
                        port->name);
                return -1;
            }
            if (binding->output_count == 0u ||
                binding->output_count > (MDC_TEST_BUFFER_BYTES / port->bytes_per_token)) {
                fprintf(stderr, "output %s count is outside the generated "
                        "buffer capacity (%u words)\n", port->name,
                        (MDC_TEST_BUFFER_BYTES / port->bytes_per_token));
                return -1;
            }
            binding->output_words = calloc(binding->output_count,
                                           port->bytes_per_token);
            if (binding->output_words == NULL) {
                fprintf(stderr, "cannot allocate output %s\n", port->name);
                return -1;
            }
        }
    }
    return 0;
}

static void free_bindings(struct file_binding *bindings)
{
    unsigned i;
    for (i = 0; i < MDC_TEST_CHANNELS; ++i) {
        free(bindings[i].input_words);
        free(bindings[i].expected_words);
        free(bindings[i].output_words);
    }
}

static void print_description(void)
{
    unsigned i;
    printf("device=%s buffer_bytes=%u channels=%u outputs=%u\n",
           MDC_TEST_DEVICE, MDC_TEST_BUFFER_BYTES, MDC_TEST_CHANNELS,
           MDC_TEST_OUTPUTS);
    printf("ports:\n");
    for (i = 0; i < MDC_TEST_CHANNELS; ++i) {
        const struct mdc_test_port *p = &mdc_test_ports[i];
        printf("  %s: channel=%u direction=%s token_bits=%u transport_bytes=%u\n", p->name,
               p->channel, p->direction == MDC_MM2S ? "input" : "output",
               p->token_bits, p->bytes_per_token);
    }
    printf("modes:\n");
    for (i = 0; i < MDC_TEST_MODE_COUNT; ++i) {
        unsigned j;
        printf("  %s: id=%u active_ports=", mdc_test_modes[i].name,
               mdc_test_modes[i].id);
        if (!mdc_test_mode_membership_known[i]) {
            printf("all generated ports (membership unavailable)\n");
            continue;
        }
        for (j = 0; j < MDC_TEST_CHANNELS; ++j)
            if (mdc_test_mode_active_masks[i] & (UINT32_C(1) << j))
                printf("%s%s", j == 0 ? "" : ",", mdc_test_ports[j].name);
        putchar('\n');
    }
}

static int write_words(const char *filename, const uint8_t *words,
                       size_t count, unsigned token_bits)
{
     FILE *file=fopen(filename,"w"); size_t i;
    unsigned bytes=transport_bytes(token_bits); char text[33];
    if(!file) { perror(filename); return -1; }
    for(i=0;i<count;i++) {
        token_hex(text, words+i*bytes, token_bits);
        if(fprintf(file,"%s\n",text)<0) { fclose(file); return -1; }
    }
    return fclose(file)==0 ? 0 : -1;
}
static int compare_words(const struct mdc_test_port *port,
                         const struct file_binding *binding)
{
    size_t i; char actual[33], expected[33];
    if(!binding->expected_words) return 0;
    if(binding->expected_count != binding->output_count) return -1;
    for(i=0;i<binding->output_count;i++) {
        token_hex(actual,binding->output_words+i*port->bytes_per_token,port->token_bits);
        token_hex(expected,binding->expected_words+i*port->bytes_per_token,port->token_bits);
        if(strcmp(actual,expected)) {
            fprintf(stderr,"%s: mismatch at token %zu: got 0x%s, expected 0x%s\n",port->name,i,actual,expected);
            return -1;
        }
    }

    return 0;
}

static double elapsed_ms(struct timespec begin, struct timespec end)
{
    return (end.tv_sec - begin.tv_sec) * 1e3 + (end.tv_nsec - begin.tv_nsec) / 1e6;
}
struct stats { unsigned n; double mean, m2; };
static void record(struct stats *s, double x)
{
    double delta = x - s->mean;
    ++s->n; s->mean += delta / s->n; s->m2 += delta * (x - s->mean);
}
static int run_hardware(struct options *options, int fd, uint32_t mode_id)
{
    struct mdc_info info = {0};
    struct file_binding *in = &options->bindings[0], *out = &options->bindings[1];
    const char *names[] = {"Host frame submission", "Userspace frame latency",
        "Submission to observed completion", "Observed completion to userspace output",
        "MDC @ARCH@ input load ioctl", "MDC START ioctl", "MDC start-to-observed-done"};
    struct stats stats[7] = {{0}};
    unsigned frame, i;
    uint32_t status = 0;
    if (ioctl(fd, MDC_GET_INFO, &info) || info.abi != MDC_ABI_VERSION ||
        info.channels != MDC_CHANNELS || info.output_ports != MDC_OUTPUTS ||
        info.buffer_bytes != MDC_BUFFER_BYTES) {
        fprintf(stderr, "Driver contract mismatch (expected @ARCH@ ABI 8)\n"); return -1;
    }
    for (frame = 0; frame < options->warmup + options->frames; ++frame) {
        struct timespec t0,tload,tstart,tdone,tout;
        if(clock_gettime(CLOCK_MONOTONIC_RAW,&t0)) goto fail;
        if(mdc_load(fd,in->input_words,MDC_INPUT_BYTES)) goto fail;
        if(clock_gettime(CLOCK_MONOTONIC_RAW,&tload)) goto fail;
        if(mdc_start(fd,mode_id)) goto fail;
        if(clock_gettime(CLOCK_MONOTONIC_RAW,&tstart)) goto fail;
        if(mdc_wait(fd,options->timeout_ms,&status)) goto fail;
        if(clock_gettime(CLOCK_MONOTONIC_RAW,&tdone)) goto fail;
        if(mdc_fetch(fd,out->output_words,MDC_OUTPUT_BYTES)) goto fail;
        if(clock_gettime(CLOCK_MONOTONIC_RAW,&tout)) goto fail;
        /* Verify every frame, including warm-up, outside measured intervals. */
        if(compare_words(&mdc_test_ports[1],out)) {
            fprintf(stderr,"Reference mismatch in frame %u\n",frame+1); return -1;
        }
        if(frame >= options->warmup) {
            double values[] = {elapsed_ms(t0,tstart),elapsed_ms(t0,tout),
              elapsed_ms(tstart,tdone),elapsed_ms(tdone,tout),elapsed_ms(t0,tload),
              elapsed_ms(tload,tstart),elapsed_ms(tload,tdone)};
            for(i=0;i<7;++i) record(&stats[i],values[i]);
        }
    }
    if(write_words(out->output_path,out->output_words,out->output_count,mdc_test_ports[1].token_bits)) return -1;
    printf("Warm-up frames: %u (excluded); measured frames: %u\n",options->warmup,options->frames);
    printf("%-54s %12s %16s\n","Measure","Mean (ms)","Sample SD (ms)");
    for(i=0;i<7;++i) {
        if(stats[i].n>1)
            printf("%-54s %12.6f %16.6f\n",names[i],stats[i].mean,sqrt(stats[i].m2/(stats[i].n-1)));
        else
            printf("%-54s %12.6f %16s\n",names[i],stats[i].mean,"N/A");
    }
    printf("PASS: %u frame(s); %u tokens / %u bytes per frame match the reference.\n",
        options->warmup+options->frames,MDC_OUTPUT_TOKENS,MDC_OUTPUT_BYTES);
    return 0;
fail:
    fprintf(stderr,"Frame %u failed: %s (status=0x%08" PRIX32 ")\n",frame+1,strerror(errno),status);
    return -1;
}

static int parse_options(int argc, char **argv, struct options *options)
{
    int i;
    memset(options, 0, sizeof(*options));
    options->device = MDC_TEST_DEVICE;
    options->format = NUMBER_HEX;
    options->timeout_ms = 10000u;
    options->warmup = 10u;
    options->frames = 100u;
    for (i = 1; i < argc; ++i) {
        const char *arg = argv[i];
        if (strcmp(arg, "--help") == 0) {
            usage(argv[0]);
            return 1;
        }
        if (strcmp(arg, "--describe") == 0) {
            options->describe = true;
            continue;
        }
        if (strcmp(arg, "--dry-run") == 0) {
            options->dry_run = true;
            continue;
        }
        if (strcmp(arg, "--mode") == 0 || strcmp(arg, "--input") == 0 ||
            strcmp(arg, "--output") == 0 || strcmp(arg, "--expect") == 0 ||
            strcmp(arg, "--count") == 0 || strcmp(arg, "--format") == 0 ||
            strcmp(arg, "--timeout-ms") == 0 || strcmp(arg, "--warmup") == 0 ||
            strcmp(arg, "--frames") == 0 || strcmp(arg, "--device") == 0) {
            const char *value;
            if (++i >= argc) {
                fprintf(stderr, "%s requires a value\n", arg);
                return -1;
            }
            value = argv[i];
            if (strcmp(arg, "--mode") == 0)
                options->mode_text = value;
            else if (strcmp(arg, "--input") == 0 &&
                     bind_path(options->bindings, value, true, false) != 0)
                return -1;
            else if (strcmp(arg, "--output") == 0 &&
                     bind_path(options->bindings, value, false, false) != 0)
                return -1;
            else if (strcmp(arg, "--expect") == 0 &&
                     bind_path(options->bindings, value, false, true) != 0)
                return -1;
            else if (strcmp(arg, "--count") == 0 &&
                     bind_count(options->bindings, value) != 0)
                return -1;
            else if (strcmp(arg, "--format") == 0) {
                if (strcmp(value, "hex") == 0)
                    options->format = NUMBER_HEX;
                else if (strcmp(value, "dec") == 0 ||
                         strcmp(value, "decimal") == 0)
                    options->format = NUMBER_DECIMAL;
                else if (strcmp(value, "auto") == 0)
                    options->format = NUMBER_AUTO;
                else {
                    fprintf(stderr, "format must be hex, dec or auto\n");
                    return -1;
                }
            } else if (strcmp(arg, "--timeout-ms") == 0) {
                if (parse_u32(value, 10, &options->timeout_ms) != 0 ||
                    options->timeout_ms == 0u || options->timeout_ms > 60000u) {
                    fprintf(stderr, "timeout must be in the range 1..60000\n");
                    return -1;
                }
            } else if (strcmp(arg, "--warmup") == 0 || strcmp(arg, "--frames") == 0) {
                uint32_t *target = strcmp(arg,"--warmup")==0 ? &options->warmup : &options->frames;
                if(parse_u32(value,10,target) || *target > 100000u ||
                    (target == &options->frames && *target == 0)) {
                    fprintf(stderr,"Invalid frame count\n"); return -1;
                }
            } else if (strcmp(arg, "--device") == 0)
                options->device = value;
            continue;
        }
        fprintf(stderr, "unknown argument: %s\n", arg);
        return -1;
    }
    if (options->describe)
        return 0;
    if (options->mode_text == NULL) {
        fprintf(stderr, "--mode is required (or use --describe)\n");
        return -1;
    }
    return 0;
}

int main(int argc, char **argv)
{
    struct options options;
    uint32_t mode_id;
    int fd = -1;
    int result;

    result = parse_options(argc, argv, &options);
    if (result != 0)
        return result < 0 ? EXIT_FAILURE : EXIT_SUCCESS;
    if (options.describe) {
        print_description();
        return EXIT_SUCCESS;
    }
    if (parse_mode(options.mode_text, &mode_id) != 0) {
        fprintf(stderr, "unknown mode '%s'; use --describe\n", options.mode_text);
        return EXIT_FAILURE;
    }
    if (validate_bindings(&options, mode_id) != 0) {
        free_bindings(options.bindings);
        return EXIT_FAILURE;
    }
    if (options.bindings[0].input_count != MDC_INPUT_TOKENS ||
        options.bindings[1].output_count != MDC_OUTPUT_TOKENS ||
        !options.bindings[1].expected_words) {
        fprintf(stderr,"Fixed hardware requires @IN_TOKENS@ input samples and @OUT_TOKENS@ reference output samples (--expect).\n");
        free_bindings(options.bindings); return EXIT_FAILURE;
    }
    /* Do not overwrite input/reference, including hardlink/symlink aliases. */
    const char *dst = options.bindings[1].output_path;
    const char *protected_paths[] = {options.bindings[0].input_path,
                                     options.bindings[1].expect_path};
    struct stat dest_st, src_st;
    for (unsigned j = 0; j < 2; ++j) {
        if (!strcmp(dst, protected_paths[j]) ||
            (stat(dst, &dest_st) == 0 && stat(protected_paths[j], &src_st) == 0 &&
             dest_st.st_dev == src_st.st_dev && dest_st.st_ino == src_st.st_ino)) {
            fprintf(stderr, "Output path aliases input/reference file.\n");
            free_bindings(options.bindings); return EXIT_FAILURE;
        }
    }
    if (options.dry_run) {
        printf("dry-run: mode %s (id=%u) is valid; no device opened\n",
               mdc_test_modes[mode_index(mode_id)].name, mode_id);
        free_bindings(options.bindings);
        return EXIT_SUCCESS;
    }
    fd = open(options.device, O_RDWR | O_CLOEXEC);
    if (fd < 0) {
        fprintf(stderr, "%s: %s\n", options.device, strerror(errno));
        free_bindings(options.bindings);
        return EXIT_FAILURE;
    }
    result = run_hardware(&options, fd, mode_id);
    close(fd);
    free_bindings(options.bindings);
    return result == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}

/* SPDX-License-Identifier: MIT */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include "mdc_config.h"
#include "mdc_user.h"

static unsigned char input[MDC_INPUT_BYTES], output[MDC_OUTPUT_BYTES];
int main(int argc, char **argv)
{
    struct mdc_info info;
    uint32_t status=0;
    unsigned long mode;
    char *end;
    FILE *f;
    int fd, rc=1;
    if (argc!=5 || strcmp(argv[2],"@IN_TOKENS@")) {
        fprintf(stderr,"Usage: %s MODE_ID @IN_TOKENS@ INPUT.bin NEW_OUTPUT.bin\n",argv[0]);
        return 2;
    }
    mode=strtoul(argv[1],&end,10);
    if (*end || !(@VALID_MODE@)) {
        fprintf(stderr,"Invalid mode ID. See mdc_test --describe.\n");
        return 2;
    }
    f=fopen(argv[3],"rb");
    if (!f) { perror(argv[3]); return 1; }
    if (fread(input,1,sizeof(input),f)!=sizeof(input) || fgetc(f)!=EOF || ferror(f)) {
        fprintf(stderr,"Expected exactly %u input bytes\n",MDC_INPUT_BYTES);
        fclose(f);
        return 1;
    }
    fclose(f);
    fd=open("/dev/" MDC_DEVICE,O_RDWR);
    if (fd<0) { perror(MDC_DEVICE); return 1; }
    if (ioctl(fd,MDC_GET_INFO,&info) || info.abi!=MDC_ABI_VERSION ||
        info.channels!=2 || info.output_ports!=1 || info.buffer_bytes!=MDC_BUFFER_BYTES) {
        fprintf(stderr,"Driver contract mismatch\n");
        goto done;
    }
    if (mdc_load(fd,input,sizeof(input)) || mdc_start(fd,mode) ||
        mdc_wait(fd,10000,&status) || mdc_fetch(fd,output,sizeof(output))) {
        perror("MDC frame");
        fprintf(stderr,"status=0x%08x\n",status);
        goto done;
    }
    f=fopen(argv[4],"wbx");
    if (!f) { perror(argv[4]); goto done; }
    if (fwrite(output,1,sizeof(output),f)!=sizeof(output)) {
        perror("write");
        fclose(f);
        goto done;
    }
    if (fclose(f)) { perror("close"); goto done; }
    printf("Completed mode %lu, %u output bytes\n",mode,MDC_OUTPUT_BYTES);
    rc=0;
done:
    close(fd);
    return rc;
}

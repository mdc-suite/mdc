# KV260 @ARCH@

This design accepts @IN_TOKENS@ tokens of @IN_BITS@ bits and produces @OUT_TOKENS@ tokens of @OUT_BITS@ bits. Use one hexadecimal logical token per line. The hardware signature is 0x@SIGNATURE@.

Build with `make userspace overlay` and `make module` on Kria. Remove previous accelerator overlays and drivers before loading the matching bitstream. Enable PL clock and reset before binding the device. Use only one overlay loader.

```sh
sudo insmod driver/mdc_frame.ko
sudo mkdir /sys/kernel/config/device-tree/overlays/mdc_frame
sudo sh -c 'cat device-tree/pl_mdc.dtbo > /sys/kernel/config/device-tree/overlays/mdc_frame/dtbo'
sudo ./userspace/mdc_probe
sudo ./userspace/mdc_test --mode @MODE_NAME@ --input @IN@=input.mem --expect @OUT@=expected.mem --output @OUT@=received.mem --warmup 10 --frames 10
```

Add `--dry-run` to validate files without the device. After successful completion, close applications, remove the overlay with `sudo rmdir /sys/kernel/config/device-tree/overlays/mdc_frame` and unload with `sudo rmmod mdc_frame`. After a timeout, interrupted transfer or hardware fault, reboot before reusing or reprogramming the board. The DMA paths retain potentially active buffers on unsafe removal.

For raw binary files, use `sudo ./userspace/mdc_run MODE_ID @IN_TOKENS@ input.bin new_output.bin` with a numeric ID from `./userspace/mdc_test --describe`. Both files contain contiguous little-endian tokens. Use a new destination filename for each run.

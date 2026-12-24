# Ultimate II+L port (work in progress)

Bring-up work for the Lattice ECP5 (`LFE5U-25F`) Ultimate II+L. Nothing here
runs the SuperCPU yet, and nothing here may be written to flash: the U2+L has no
known untouched recovery bank. Load images into SRAM only; a power cycle
restores the stock firmware.

## Passive probe

Never drives the expansion port. Blinks `LED_CARTn` and measures PHI2 and the
board clocks.

```sh
make -C lattice probe                      # container build
openFPGALoader -c usb-blaster -m lattice/build/probe/u2pl_probe.bit
python3 lattice/tools/read_probe.py
```

The build unpacks the finished bitstream and fails unless it drives exactly the
pins listed in `probe/check_drivers.py`.

JTAG is on the 14-pin header the WiFi module normally occupies: 1 GND, 3 TMS,
5 TDI, 7 TCK, 9 TDO, 13 +3.3 V. The even-numbered signals are 1.8 V.

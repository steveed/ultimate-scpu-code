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
pins listed in `probe/drivers.txt`.

## Memory test

Calibrates the DDR2 memory and tests all 64 MB for ever, with a small RISC-V
CPU. Uses the upstream Lattice memory controller (`rtl/upstream`) and, like the
probe, never drives the expansion port.

```sh
make -C lattice memtest-sim                # firmware against a faulty memory model
make -C lattice memtest                    # container build
openFPGALoader -c usb-blaster -m lattice/build/memtest/memtest.bit
python3 lattice/tools/read_memtest.py
```

`LED_CARTn` blinks while the system clock runs; `LED_SDACTn` lights once the
memory interface has started. The first pass covers only 1 MB; later ones cover
everything. The simulation does not model the DDR2 pins or their start-up.

## Bus listener

Records the expansion port without driving it. This is the first image that can
connect the slot buffers (`SLOT_BUFFER_EN`); it does so only while
`read_bus.py` is recording, and every bus line is an input.

```sh
make -C lattice listen-sim
make -C lattice listen
openFPGALoader -c usb-blaster -m lattice/build/listen/listen.bit
python3 lattice/tools/read_bus.py
```

Measured on a C128: `SLOT_PHI2` arrives inverted, so the CPU owns the bus while
the pin is **low**.

## SuperCPU core

There is no image to load yet. The core is shared with the Cyclone build in
`../quartus`, where its options default to what they were. It runs at 50 MHz here
instead of 62.5, and with `g_register_access`: the 65816's address is registered
before it is decoded, which costs one clock for everything except a correctly
predicted fetch.

    make scpu-trial     # places the core alone; does it meet 50 MHz?
    make scpu-sim       # random programs with and without g_register_access

The 65816 needs two clocks for its own paths, as in `quartus/ultimate-scpu128.sdc`.
nextpnr cannot express that, so `tools/split_clock.py` gives those registers a
second buffer on the same clock and `tools/check_timing.py` verifies every path
and the skew between the buffers. Trust that check, not nextpnr's own summary.

## JTAG header

JTAG is on the 14-pin header the WiFi module normally occupies: 1 GND, 3 TMS,
5 TDI, 7 TCK, 9 TDO, 13 +3.3 V. The even-numbered signals are 1.8 V.

# Ultimate II+L port (work in progress)

The SuperCPU for the Lattice ECP5 (`LFE5U-25F`) Ultimate II+L, and the images that
led up to it. Built with open-source tools in a container. It runs from SRAM, loaded
over JTAG; a power cycle restores the stock firmware. Do not write any of this to
flash: the U2+L has no known untouched recovery bank.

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

## SuperCPU

Runs an NTSC C128DCR with an MMU adapter, the only machine tried so far: C128 mode in 40
and 80 columns, C64 mode by `GO64` or the Commodore key, resets, loading from disk with
JiffyDOS, and Metal Dust. BASIC ran for almost ten hours without a fault. Saving to disk
and PAL are untested. The core, bus logic and firmware are shared with the Cyclone
build in `../quartus` and `../firmware`, where their options default to what they
were. What differs here:

- 50/100/200 MHz instead of 62.5/125/250, so bus delays are set to the nearest equal
  time. The points at which reads are sampled are calculated, not tuned on boards.
- `g_register_access`: the 65816's address is registered before it is decoded, which
  costs one clock for everything except a correctly predicted fetch.
- A RISC-V replaces the Nios. `scpu/fw/platform.c` calibrates the DDR2 and takes the
  ROM over JTAG, then the shared firmware starts.

Build and test:

    make scpu               # build/scpu/scpu.bit, from the best of twelve seeds
    make scpu-system-sim    # the design with its firmware next to a model C128
    make scpu-sim           # random programs with and without g_register_access
    make scpu-trial         # places the core alone
    make scpu-raster-sim    # is 1 MHz exactly 1 MHz? Metal Dust's raster search

`make -f scpu/build.mk replies-sim`, in the container, tests that no DDR2 read goes
unanswered when the clocks are out of phase. `tools/scpu.py status` shows what the core,
the firmware and the DDR2 are waiting for.

Loading the image drives nothing on the expansion port. That takes both the firmware
and an arm command, which only `run` sends. Supply your own SuperCPU DOS 2.04 ROM:

    openFPGALoader -c usb-blaster -m build/scpu/scpu.bit
    python3 tools/scpu.py status
    python3 tools/scpu.py load supercpu.dos.2.04.bin
    python3 tools/scpu.py run        # takes over the C128
    python3 tools/scpu.py release    # lets go of it

Timing: trust `tools/check_timing.py` (`build/scpu/timing.txt`), not nextpnr's own
summary. nextpnr cannot express the 65816's two-clock paths, for which
`tools/split_clock.py` makes a second buffer on the same clock, and it ignores paths
between clocks and to pins. `tools/place_pins.py` keeps the last gate of each bus pin
beside its pad. Even so, the bus is released later after PHI2 than on the Cyclone,
which matters in C64 mode.

## JTAG header

JTAG is on the 14-pin header the WiFi module normally occupies: 1 GND, 3 TMS,
5 TDI, 7 TCK, 9 TDO, 13 +3.3 V. The even-numbered signals are 1.8 V.

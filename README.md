# Ultimate SuperCPU

Ultimate SuperCPU is an experimental, clean-room FPGA recreation of the CMD
SuperCPU 128 for the original Cyclone IV-based Ultimate II+ cartridge.

This project is based on portions of Gideon Zweijtzer's
[1541ultimate](https://github.com/GideonZ/1541ultimate) repository, which is
open-source code provided under the GNU General Public License, version 3
(GPL-3.0). This project is released under the same license; see
[LICENSE](LICENSE).

> **Supported computers:** This project works only on original Commodore 64
> and Commodore 128 computers. It does not work reliably on the Commodore 64
> Ultimate (64U).

The goal is to reproduce the original accelerator's observable hardware
behavior closely enough that CMD's unmodified SuperCPU DOS ROM and existing
Commodore 64 and Commodore 128 software can run against a real host computer.
This is not a software emulator or a replacement C128 core. The FPGA supplies
the accelerated 65C816, memory system, SuperCPU registers, and bus control while
continuing to use the computer's physical VIC-IIe, VDC, SID, CIAs, MMU, RAM,
keyboard, and serial bus.

**Project status:** active hardware development. The current implementation
boots CMD SuperCPU DOS 2.04 on a physical C128 fitted with an
[MMU SuperAdapter](https://corei64.com/shop/#supercpu128-mmu) and displays the original 80-column startup banner:

```text
16MB SUPERCPU DOS 2.04 (C)1997 CMD
```

Demonstration videos on YouTube:

- [Ultimate SuperCPU demo 1](https://www.youtube.com/watch?v=Uxm9zocw4PA)
- [Ultimate SuperCPU demo 2](https://www.youtube.com/watch?v=xKO5Xjew114)
- [Ultimate SuperCPU demo 3](https://www.youtube.com/watch?v=fhbV2F6GL8w)

The project also has a hardware-validated Bank-1 updater and power-on flash
loader for the original Ultimate II+. The installation is reversible: running
the official Ultimate updater restores the stock firmware. See
[Restoring stock Ultimate II+ firmware](#restoring-stock-ultimate-ii-firmware)
below.

> **Hardware and warranty warning:** This project targets only the original
> Cyclone IV-based Ultimate II+ cartridge. It is not compatible with the newer
> Lattice-based Ultimate II+L. Flashing unofficial FPGA images may void support
> or warranty coverage from Gideon's Logic. This is experimental hardware;
> build, flash, and use it entirely at your own risk.
>
> Native Commodore 128 mode requires an
> [MMU SuperAdapter](https://corei64.com/shop/#supercpu128-mmu). It is not
> optional; a genuine SuperCPU 128 without the adapter boots in SuperCPU 64
> mode.

> **Disclaimer:** I cannot be held responsible for any problems or issues you
> face as a result of using this project. I will gladly attempt to assist if
> you find yourself in a bind, but "Ultimately", the decision to perform this
> mod is solely up to you.

## Build and installation

### For users: install the release kit

If you only want to use Ultimate SuperCPU, follow
**[release/README.txt](release/README.txt)**. No FPGA toolchain or source
build is required:

1. Place your legally obtained `supercpu.dos.2.04.bin` beside the checked-in
   release kit in `release/`.
2. Run `make-updater.bat`. It verifies and injects the ROM locally, producing
   the self-contained `ultimate-scpu128.u2p`.
3. Copy that file to a USB stick and run it from the Ultimate menu.

### For developers: build from source

See **[Building and Installing From Source](BUILDING.md)** for the complete
beginner guide. It covers:

- installing the required Quartus 18.1 toolchain;
- placing and checking the legally obtained 128 KiB DOS ROM;
- building the firmware, FPGA image, and ROM-free updater template;
- temporary FPGA programming through JTAG;
- persistent Bank-1 installation from USB; and
- recovery to official Ultimate II+ firmware through the untouched Bank 0.

### Deep recovery

If the Ultimate-II+ recovery bank itself is damaged and the middle-button
power-on recovery no longer works, use the hardware-tested
[Bank 0 deep-recovery runbook](docs/u2plus-bank0-recovery.md). That emergency
procedure identifies the exact legacy recovery-enabled updater and preserves
the SuperCPU installation in Bank 1.

## Restoring stock Ultimate II+ firmware

Installing Ultimate SuperCPU writes only Bank 1. The stock recovery image in
Bank 0 is never touched, so the cartridge can be returned to official firmware
with the official Ultimate updater:

1. Obtain the official Ultimate II+ updater named `update_v3.15a.u2p` and copy
   it to a USB stick.
2. Disconnect any USB-Blaster; a connected JTAG programmer can interfere with
   FPGA reconfiguration.
3. Insert the stick and hold the **middle** cartridge button while powering
   on. Bank 0 boots the stock recovery environment.
4. Run `update_v3.15a.u2p` from the Ultimate menu to restore Bank 1.

Use the same procedure if a SuperCPU installation is interrupted. The expected
file size and SHA-256 digest of the official updater are listed in
[Building and Installing](BUILDING.md#recovery-to-stock-ultimate-firmware).

## Project goals

- Recreate the SuperCPU 128's 65C816 execution environment and software-visible
  register behavior.
- Preserve the original memory model, including writable ROM shadows, two C128
  RAM banks, C64 mode, and up to 16 MB of SuperRAM.
- Run local code at accelerator speed while synchronizing accesses to physical
  C64/C128 hardware with the host bus.
- Support native C128 operation through the MMU SuperAdapter, which the
  original hardware also requires for 128 mode.
- Match real SuperCPU timing and compatibility through measurements from
  original hardware, logic-analyzer captures, targeted diagnostics, and
  differential tests.
- Keep the implementation small enough to understand, instrument, and improve
  without importing the complete Ultimate firmware application.

## How it works

The implementation divides responsibility among three cooperating parts:

1. A P65C816 soft core executes the original CMD ROM from a fast DDR2-backed
   memory map.
2. FPGA bus logic parks the host 8502 with `/DMA`, mirrors host-visible memory,
   and converts accesses to real C128 devices into correctly timed expansion
   bus cycles.
3. A small Nios power-on loader calibrates DDR2, validates and loads the runtime
   and ROM from Bank 1, then transfers control to the runtime supervisor.

```text
                       Ultimate II+
              +---------------------------+
CMD ROM ----> | DDR2 shadows and SuperRAM | <----> P65C816
              +-------------+-------------+
                            |
                     SuperCPU/MMU model
                            |
                    timed slot bus master
                            |
              +-------------+-------------+
              |       physical C128       |
              |  MMU, VIC, VDC, SID, CIA  |
              +---------------------------+
```

Most CPU-only reads and writes stay inside the FPGA memory system. Operations
that must affect a real chip are serialized onto the roughly 1 MHz host bus.
This split is the central engineering problem: the accelerated machine must be
fast locally without allowing the FPGA's shadow state and physical C128 state
to disagree.

The original SuperCPU 128 also relies on signals that do not exist at the
cartridge edge. Native C128 mode therefore requires an MMU SuperAdapter
installed inside the computer, exactly as it does with a genuine SuperCPU 128.
The adapter itself is not part of this project and is not documented here.

## Confirmed milestones

The following behavior has been exercised on physical hardware:

- DDR2 initialization, phase calibration, ROM loading, and sustained shadow
  execution.
- Safe 8502 takeover and release using the Ultimate II+ expansion bus.
- Native C128 cold boot under the P65C816 using the original CMD DOS image.
- SuperCPU control/status registers, speed switching, JiffyDOS selection, and
  the main banked memory paths used during boot.
- C128 MMU modeling, MMU-write pacing, two 64 KiB host RAM shadows, writable ROM
  shadowing, and the SuperRAM address window.
- Sampling of the physical 40/80-column key before takeover.
- Native C128 operation with the MMU SuperAdapter, including direct access to
  the physical VDC.
- Capture of the physical C128 character ROM before the accelerated CPU starts.
- Real 80-column startup output, keyboard operation, reset recovery, and the
  C128-to-C64 mode transition path.
- Hardware-validated startup selection across all four supported cases: C128
  with adapter and C= up enters SuperCPU 128 mode; C= held, an absent adapter,
  or a native C64 enters SuperCPU 64 mode.
- Timed cartridge-bus reads and writes to the physical VIC, SID, CIA, color
  RAM, and VDC paths.
- Persistent Bank-1 installation from an Ultimate `.u2p` file, automatic
  power-on loading, and recovery to stock firmware through untouched Bank 0.

Because the untouched stock recovery image runs before Bank 1 and does not
hold the host in reset, a C128 may show its normal startup screen during the
power-on handoff. The Bank-1 SuperCPU image starts afterward.

The current fast CPU path can advance at up to 31.25 MHz internally. Accesses
that leave the FPGA incur synchronization and device-specific waits, so this
number is not the software-visible speed of every workload. The original unit
is nominally a 20 MHz accelerator, and matching its effective timing remains a
compatibility target rather than an assumed consequence of clock frequency.

## Work in progress

The project should currently be treated as a research prototype. Active work
includes:

- cycle-level timing parity for VIC, CIA, MMU, and other physical I/O accesses;
- broader C64 mode, C128 mode, IEC, JiffyDOS, interrupt, and software
  compatibility testing;
- warm-reset, cold-start, and mode-transition robustness across machines; and
- timing closure and repeatable release-quality FPGA artifacts.

The Commodore 64 Ultimate (64U) is not a supported host. The regular release
can boot into SuperCPU 64 mode there with **Cartridge Preference** set to
**External**, but it does not run reliably.

A successful DOS banner and persistent boot prove the full startup chain, but
they do not prove that all software, graphics modes, peripherals, or edge-case
bus timings are correct.

## Hardware requirements

### For users

Everything needed to install and run the release kit. No FPGA toolchain or
JTAG hardware is required.

- An original Ultimate II+ using the Intel/Altera Cyclone IV E
  `EP4CE22F17C8` FPGA. Do not use an Ultimate II+L; its Lattice FPGA and
  hardware platform are not supported.
- An original Commodore 64 or Commodore 128. Native C128 mode needs a
  Commodore 128.
- For native C128 mode, a CMD MMU SuperAdapter or an electrically equivalent
  adapter such as the
  [SuperCPU 128 MMU adapter from Corei64](https://corei64.com/shop/#supercpu128-mmu).
  Without one, the original card's required result is SuperCPU 64 mode rather
  than native C128 mode.
- A USB stick for persistent `.u2p` installation.
- A stable power supply and clean cartridge/adapter connections.
- A legally obtained 128 KiB SuperCPU DOS 2.04 ROM, used locally to create
  your personalized updater.

The distributed template contains no ROM; the host injector authenticates your
ROM before creating a personalized `.u2p`.

### For developers

Everything in the user list, plus:

- An Altera-compatible USB-Blaster and JTAG access to the Ultimate II+ for
  temporary FPGA programming and debugging.
- A Commodore 128 with an MMU SuperAdapter for native C128-mode testing.
- The same legally obtained ROM for development builds. Keep the standalone
  ROM outside the repository and do not commit it.

The required Quartus 18.1 toolchain and build steps are covered in
[Building and Installing](BUILDING.md).

## Repository layout

```text
quartus/                 Quartus projects, constraints, and active FPGA RTL
quartus/rtl/cpu/         P65C816 soft processor
quartus/rtl/scpu128/     SuperCPU memory map, registers, and execution bridge
quartus/rtl/cart_bus/    Expansion-port timing and DMA bus master
quartus/rtl/memory/      DDR2 controller and shared memory infrastructure
firmware/loader/         Power-on flash loader baked into FPGA boot memory
firmware/scpu128/        Main takeover and runtime supervision firmware
firmware/persist/        Persistent APPL manifest and Bank-1 updater tools
firmware/common/         Shared Nios register definitions and startup code
release/                 ROM-free template, local injector, checksum, instructions
sim/                     ModelSim testbenches and launch scripts
tests/                   65816 and hardware-facing C64/C128 test programs
known_good/              Local named artifacts from hardware tests (ignored)
docs/                    Bank 0 deep-recovery runbook
```

Generated Quartus databases, simulation work libraries, normal firmware result
directories, and local `known_good/` artifacts are intentionally ignored by
Git.

## Development principles

- Treat measurements from a real CMD SuperCPU 128 as the behavioral reference.
- Prefer small, observable experiments over speculative changes to bus logic.
- Preserve raw captures and known-good artifacts so conclusions can be checked.
- Separate host-owned state, FPGA shadow state, and physical-chip side effects.
- Do not hide incompatibilities behind ROM patches when the hardware contract
  can be reproduced.
- Never assume a successful compile is a safe bitstream; timing and hardware
  behavior both have to pass.

The long-term finish line is simple to state and difficult to achieve: install
the Ultimate II+ and adapter, power on a C128, and have original SuperCPU
software behave as though a real CMD SuperCPU 128 were attached.

## License

Ultimate SuperCPU is released under the GNU General Public License, version 3.
See [LICENSE](LICENSE) for the full text. It is based on portions of Gideon
Zweijtzer's [1541ultimate](https://github.com/GideonZ/1541ultimate), which is
distributed under the same license.

Bundled third-party components keep their own licenses. The P65C816 soft
processor in `quartus/rtl/cpu/p65c816/` is MIT-licensed; see the license file
in that directory.

The `tests/` directory includes prebuilt Windows tools for convenience. They
are not part of this project:

- `c1541.exe` and `petcat.exe` are portions of the
  [VICE](https://sourceforge.net/projects/vice-emu/) emulator project. Refer to
  its SourceForge home for source code, licensing, documentation, and current
  releases.
- `64tass.exe` is the [64tass](https://sourceforge.net/projects/tass64/)
  cross-assembler, also hosted on SourceForge.

The CMD SuperCPU DOS ROM is not part of this repository and is not covered by
this license.

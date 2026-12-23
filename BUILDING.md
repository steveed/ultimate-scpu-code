# Building and Installing Ultimate SuperCPU

This guide is written for someone using Windows who has not previously built
or programmed an FPGA project. Read the hardware warning in [README.md](README.md)
before continuing.

The instructions target only the original Ultimate II+ with the Intel/Altera
Cyclone IV E `EP4CE22F17C8`. Do not use these files on an Ultimate II+L.
Persistent installation has been validated on Ultimate II+ rev D hardware.

## Choose a path

There are three related workflows:

1. **Create and install the validated release:** place your legal DOS 2.04 ROM
   beside the checked-in release kit and run `make-updater.bat`. Copy its
   personalized `.u2p` to USB and run it from the stock Ultimate menu. This does
   not require Quartus, JTAG, Python, or a source build.
2. **Build a release template from source:** build the firmware and FPGA image,
   create a ROM-free template, then use the same host injector to produce a
   local `.u2p` for testing.
3. **Load an FPGA image temporarily over JTAG:** useful while developing RTL.
   This changes the FPGA only until power is removed. The current SOF contains
   a flash loader, so it also needs a matching APPL payload already installed
   in Bank 1.

The old two-step `nios2-download` boot-ELF/runtime-ELF procedure predates the
power-on flash loader and is no longer the normal startup path.

## Install the validated release

If you only want to install the release, follow `release/README.txt`. Keep these
distributed files together:

```text
release/ultimate-scpu128-template.bin
release/make-updater.bat
release/make-updater.ps1
release/README.txt
release/SHA256SUMS.txt
```

The template contains no CMD ROM and cannot install by itself. Put this file in
the same `release` folder before running `make-updater.bat`:

```text
supercpu.dos.2.04.bin
size:   131072 bytes
sha256: 30314d1ce44a8d262ef8adf0ecf2552d9b20b13763686381c57a697bd56039f3
```

On success the script creates `release/ultimate-scpu128.u2p`, which contains
your ROM and must not be redistributed.

## Source-build prerequisites

Install the following on the Windows PC:

- Intel FPGA Lite 18.1, including Quartus Prime and Nios II EDS.
- Git for Windows.
- Python 3 available on `PATH` as `python`.
- An Altera-compatible USB-Blaster and its driver for JTAG development.
- A legally obtained, unmodified 128 KiB SuperCPU DOS 2.04 ROM.

The Makefiles assume these default Intel installation paths:

```text
C:\intelFPGA_lite\18.1\quartus
C:\intelFPGA_lite\18.1\nios2eds
C:\intelFPGA_lite\18.1\modelsim_ase
```

Override the Makefile tool variables if Quartus is installed elsewhere.

The examples below assume these folders:

```text
D:\Development\Repos\ultimate-scpu
D:\Development\Repos\1541ultimate-upstream
C:\SCPU-ROM\supercpu.dos.2.04.bin
```

Replace those paths if your files live elsewhere.

## Open the correct terminal

From the Windows Start menu, open:

```text
Intel FPGA Lite 18.1 > Nios II Command Shell
```

Use that shell for all source-build commands in this guide. Confirm the tools:

```sh
quartus_sh --version
nios2-elf-gcc --version
python --version
```

Quartus must report version 18.1. The Nios compiler used by the validated
release is GCC 5.3.0.

### Automated Windows batch files

Two batch files at the repository root automate the command sequences below.
Run either one from the Intel FPGA Lite 18.1 Nios II Command Shell:

```bat
build-updater.bat [ROM_FILE] [UPSTREAM_DIR] [USB_DESTINATION]
build-jtag.bat [ROM_FILE] [JTAG_CABLE]
```

With no arguments, the ROM defaults to
`C:\SCPU-ROM\supercpu.dos.2.04.bin`; the scripts prompt for the USB destination
or JTAG cable when needed. Both validate the ROM, toolchain, Quartus flow, and
timing report before using the result. They perform clean firmware and Quartus
builds so ignored output left by another branch cannot be reused accidentally.

`build-updater.bat` builds and verifies the ROM-free release template, then
uses the local ROM to create and verify a personalized `.u2p`. It can copy that
finished updater to a USB stick. The final Bank-1 write still happens
interactively on the Ultimate II+ by running the updater and selecting **Yes**.
A PC batch file cannot safely bypass that on-device confirmation.
`build-jtag.bat` builds and programs only the volatile SOF; it does not write
either flash bank.

## Clone the project

In the Nios II Command Shell:

```sh
cd D:/Development/Repos
git clone https://github.com/xlar54/ultimate-scpu.git
cd ultimate-scpu
git switch main
```

If the repository is already cloned, enter it and update `main` instead:

```sh
cd D:/Development/Repos/ultimate-scpu
git switch main
git pull --ff-only
```

## Place and verify the ROM

Keep the ROM outside the repository. Put the file at this example path:

```text
C:\SCPU-ROM\supercpu.dos.2.04.bin
```

Check its size in the Nios II Command Shell:

```sh
wc -c C:/SCPU-ROM/supercpu.dos.2.04.bin
```

The first number must be exactly `131072`. Also verify its identity:

```sh
sha256sum C:/SCPU-ROM/supercpu.dos.2.04.bin
```

The digest must be
`30314d1ce44a8d262ef8adf0ecf2552d9b20b13763686381c57a697bd56039f3`.
The ROM is never copied into Git or the distributed template. The host-side
injector places it into your locally generated `.u2p`; do not redistribute that
personalized file.

## Build firmware and FPGA files

From the repository root, build the Nios firmware:

```sh
make -C firmware SCPU_ROM=C:/SCPU-ROM/supercpu.dos.2.04.bin
```

This produces, among other files:

```text
firmware/scpu128/result/ultimate-scpu128-firmware.elf
firmware/boot/result/ultimate-scpu128-boot.elf
```

The boot ELF remains useful to developers, but the normal power-on path now
uses the loader baked into the SOF.

Build the FPGA image:

```sh
make -C quartus scpu128
```

This command regenerates the Nios Platform Designer subsystem, builds the
power-on loader, bakes its HEX file into boot memory, and runs the full Quartus
compile. It produces:

```text
quartus/output_files/ultimate-scpu128.sof
quartus/output_files/ultimate-scpu128.rbf
quartus/output_files/ultimate-scpu128.flow.rpt
quartus/output_files/ultimate-scpu128.sta.summary
```

The fitter seed is recorded in `quartus/ultimate-scpu128.qsf`; do not change it
casually. Confirm the flow status and inspect every negative slack entry:

```sh
grep "Flow Status" quartus/output_files/ultimate-scpu128.flow.rpt
grep -n "Slack : -" quartus/output_files/ultimate-scpu128.sta.summary
```

A successful compile does not by itself make a bitstream safe. The release
build has non-negative setup and hold slack at every reported timing corner.
Both root batch files reject any negative slack without an override. Resolve
the design or placement issue and rebuild; do not package or JTAG-program it
merely because Quartus completed successfully.

## Build the persistent payloads

Build and test the host-side manifest tools, then build the byte-swap helper:

```sh
make -C firmware/persist clean all check
gcc -std=c99 -Wall -Wextra -O2 firmware/persist/tools/swap.c -o firmware/persist/tools/swap.exe
mkdir -p firmware/persist/result
```

Extract the runtime and ROM sections. The extracted ROM is used only to verify
that the linked firmware contains the supplied source ROM; the release APPL
template is packed with a zero-filled slot instead:

```sh
nios2-elf-objcopy -O binary --only-section=.text --only-section=.rwdata firmware/scpu128/result/ultimate-scpu128-firmware.elf firmware/persist/result/runtime.bin
nios2-elf-objcopy -O binary --only-section=.scpu_rom firmware/scpu128/result/ultimate-scpu128-firmware.elf firmware/persist/result/rom.bin
```

The runtime must be in the range 1..32768 bytes and the ROM must be exactly
131072 bytes. Confirm them:

```sh
wc -c firmware/persist/result/runtime.bin firmware/persist/result/rom.bin
```

Convert the RBF to the bit-reversed BOOTFPGA payload, create the zero-filled
ROM placeholder, then build and verify the APPL template:

```sh
firmware/persist/tools/swap.exe quartus/output_files/ultimate-scpu128.rbf firmware/persist/result/scpu128-bootfpga.swp
python -c "from pathlib import Path; Path(r'firmware/persist/result/rom-template-zero.bin').write_bytes(bytes(131072))"
firmware/persist/pack_app.exe firmware/persist/result/scpu128-appl-template.blob --entry 0x0 0x0:firmware/persist/result/runtime.bin 0x04f00000:firmware/persist/result/rom-template-zero.bin
firmware/persist/verify_app.exe firmware/persist/result/scpu128-appl-template.blob
```

`verify_app` must report `OK`, two segments, entry `0x00000000`, runtime at
`0x00000000`, and the 128 KiB zero-ROM segment at `0x04f00000`.

## Prepare the upstream updater dependency

The final `.u2p` uses the stock Ultimate II+ updater framework. It is built from
a separate, pinned upstream checkout; the upstream repository is not modified
or pushed by this project.

From `D:/Development/Repos`:

```sh
git clone https://github.com/GideonZ/1541ultimate.git 1541ultimate-upstream
cd 1541ultimate-upstream
git checkout dddd29b25d64c79d3a8cab95d8b86e1f8cafb816
git submodule update --init software/httpd software/lwip
cd ../ultimate-scpu
```

Only the `software/httpd` and `software/lwip` submodules are needed for this
updater. Build the required upstream artifacts:

```sh
make -C ../1541ultimate-upstream/tools hex2bin
make -C ../1541ultimate-upstream/software/nios_appl_bsp
make -C ../1541ultimate-upstream/target/libs/nios2/lwip
```

If these are already built at the pinned commit, the commands are harmless.

## Build the `.u2p`

Still in the Nios II Command Shell and at the Ultimate SuperCPU repository root:

```sh
bash firmware/persist/updater/build_u2p.sh firmware/persist/result/scpu128-bootfpga.swp firmware/persist/result/scpu128-appl-template.blob ../1541ultimate-upstream
```

The script page-pads both payloads, builds the updater against the pinned
upstream checkout, and publishes the no-toolchain end-user kit:

```text
release/ultimate-scpu128-template.bin
release/make-updater.bat
release/make-updater.ps1
release/README.txt
release/SHA256SUMS.txt
```

Verify the package generated by your build:

```sh
cd release
sha256sum -c SHA256SUMS.txt
cd ..
```

Every listed release file must report `OK`. Now create a local personalized
updater with the legal ROM:

```bat
copy C:\SCPU-ROM\supercpu.dos.2.04.bin release\supercpu.dos.2.04.bin
release\make-updater.bat
```

The script must report `SUCCESS` and create both
`release/ultimate-scpu128.u2p` and its `.sha256` sidecar. These personalized
files and the copied ROM are ignored by Git. Remove them before publishing or
sharing the ROM-free release folder.

## Temporary JTAG programming

JTAG programming loads a SOF into volatile FPGA configuration memory. It does
not write either flash bank, and a power cycle discards the temporary SOF.

**Important:** the current SOF immediately runs its baked power-on loader. That
loader expects a matching APPL payload in Bank 1. For the current `main`, first
install a personalized `.u2p` generated from the checked-in release kit, or
install the `.u2p` built from the same source as the SOF. A SOF by itself is
not a complete SuperCPU image.

1. Power the C128 off.
2. Insert the Ultimate II+ and, for native C128 mode, the MMU SuperAdapter.
3. Connect the USB-Blaster to the Ultimate II+ JTAG connector and the PC.
4. Power the C128 on.
5. In the Nios II Command Shell, list the programmer cables:

```sh
quartus_pgm -l
```

Use the exact cable name shown. For example:

```sh
quartus_pgm -c "USB-Blaster [USB-0]" -m JTAG -o "p;quartus/output_files/ultimate-scpu128.sof"
```

Quartus must report successful programming. The baked loader then reads and
validates the APPL from Bank 1, calibrates DDR2, loads the runtime and ROM, and
starts the accelerator. There is no separate ROM command and no normal
`nios2-download` step.

To discard the temporary SOF, power off and disconnect the USB-Blaster before
powering on again. Whatever is installed persistently in Bank 1 remains there.

## Persistent installation

Persistent installation writes only Bank 1. Bank 0 remains the recovery image.

1. Disconnect the USB-Blaster/JTAG cable.
2. Copy the locally generated `release/ultimate-scpu128.u2p` to a USB stick
   readable by the Ultimate II+. The ROM file is not needed on the stick because
   the generated updater already contains it.

```text
ultimate-scpu128.u2p
```

3. Insert the stick and boot the stock Ultimate menu. If SuperCPU is already
   installed, hold the middle cartridge button while powering on to boot
   recovery Bank 0 first.
4. Browse to `ultimate-scpu128.u2p` and choose **Run Update**.
5. At `Install SuperCPU 128 to Bank 1?`, the default is **No**. Deliberately
   select **Yes** to proceed.
6. Wait for `Done. SuperCPU 128 installed.` Do not interrupt power while the
   updater is writing.
7. Power the C128 off, remove the USB stick if desired, and power it on again.

The cartridge now loads Ultimate SuperCPU from Bank 1 whenever power is applied.
The untouched recovery image in Bank 0 always runs first. It does not hold the
C128 in reset while it requests the Bank-1 reconfiguration, so the normal C128
startup screen may appear during that handoff. This does not indicate an
installation failure; the Bank-1 image starts afterward.

## Recovery to stock Ultimate firmware

The recovery bank is not touched by the SuperCPU updater.

1. Obtain the official Ultimate II+ updater named `update_v3.15a.u2p`.
2. Verify that it is exactly `2587584` bytes and has this SHA-256 digest:

```text
923c512089eeecd506d221fb30fc695b4741d9dfc88328a373f2f9076526e546
```

3. Disconnect the USB-Blaster. A connected JTAG programmer can interfere with
   FPGA reconfiguration and make recovery appear not to work.
4. Copy the official updater to a USB stick and insert it.
5. Hold the **middle** cartridge button while powering on. Bank 0 boots the
   stock recovery environment.
6. Run `update_v3.15a.u2p` from the Ultimate menu to restore Bank 1.

Use the same recovery procedure if a SuperCPU installation is interrupted.

If holding the middle button cannot open the recovery environment because
Bank 0 itself is damaged, do not run an arbitrary updater or overwrite both
banks. Follow the hardware-tested
[Ultimate-II+ Bank 0 Deep Recovery](docs/u2plus-bank0-recovery.md) runbook. It
records the exact recovery-enabled 3.1d-v2 release, hashes, JTAG launch steps,
prompt choices, and cold-boot acceptance test used to restore this board while
preserving the SuperCPU runtime in Bank 1.

## Loader blink codes

If the power-on loader cannot start the runtime, the cartridge LED repeats a
bounded blink code:

```text
1 blink   SPI flash selection, JEDEC, or read failure
2 blinks  DDR2 initialization or calibration failure
3 blinks  invalid APPL manifest or target policy
4 blinks  runtime or ROM payload CRC mismatch
5 blinks  unsafe handoff state
```

The host-bus gate remains closed on every loader failure.

## Common build failures

- `lwip/opt.h: No such file or directory`: initialize `software/lwip` in the
  pinned upstream checkout.
- `http_codes.h: No such file or directory`: initialize `software/httpd`.
- Missing `libhal_bsp.a`, `crt0.o`, `liblwip.a`, or `hex2bin`: run the upstream
  prerequisite `make` commands above.
- `quartus_pgm` shows no cable: install the USB-Blaster driver, reconnect the
  programmer, and rerun `quartus_pgm -l`.
- Recovery stays on the SuperCPU image: power off, disconnect JTAG completely,
  then hold the middle button while applying power.
- The updater prompt returns without writing: **No** is intentionally selected
  by default; explicitly choose **Yes**.

Never insert or remove the cartridge or MMU adapter while the C128 is powered.

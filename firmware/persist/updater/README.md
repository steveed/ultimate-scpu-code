# SCPU128 Bank-1 Installer

This directory builds the ROM-free release template used to install Ultimate
SuperCPU into flash Bank 1. Bank 0 recovery is never written.

End users do not build this source. They use the files in `release/`, place
their legally obtained `supercpu.dos.2.04.bin` beside them, and run
`make-updater.bat`. The host script verifies and injects the ROM, repairs all
integrity fields, and emits a normal self-contained `ultimate-scpu128.u2p`.

The cartridge updater does not mount USB storage or read a separate ROM file.

## Production Sources

- `update.cc`: default-No confirmation, fail-closed patch-record validation,
  Bank-1 selection, and stock `flash_buffer()` calls for BOOTFPGA and APPL.
- `update_binaries.s`: embeds the two page-padded payloads.
- `preflight.{c,h}` and `test_preflight.c`: payload bounds and CRC gate.
- `rom_patch.{c,h}` and `test_rom_patch.c`: versioned TEMPLATE/READY record
  and on-device validation policy.
- `gen_payload_info.c`: emits padded payload lengths and CRCs.
- `installer.mk`: staged Nios updater Makefile.
- `build_u2p.sh`: builds the ROM-free template and complete release kit.
- `make-updater.bat` and `make-updater.ps1.in`: no-toolchain host injector.
- `release-readme.txt`: single end-user create/install/recovery guide.
- Shared manifest and CRC code lives in `../u2p_manifest.{c,h}`.

The retired USB-reading updater experiment is preserved only under the ignored
`temp/archive/` tree and is not part of this build.

## Maintainer Build

The updater is packaged against a local `1541ultimate-upstream` checkout at
commit `dddd29b25d64c79d3a8cab95d8b86e1f8cafb816`. The required Nios libraries,
submodules, toolchain, FPGA build, ROM audit, and APPL-template commands are
documented in the top-level [BUILDING.md](../../../BUILDING.md).

The final packaging command is:

```sh
firmware/persist/updater/build_u2p.sh \
  firmware/persist/result/scpu128-bootfpga.swp \
  firmware/persist/result/scpu128-appl-template.blob \
  ../1541ultimate-upstream
```

The APPL input must contain the runtime plus an exactly 128 KiB zero-filled ROM
segment. `build_u2p.sh` page-pads both payloads, builds the stock updater closure
with the fail-closed patch record, and publishes:

```text
release/ultimate-scpu128-template.bin
release/make-updater.bat
release/make-updater.ps1
release/README.txt
release/SHA256SUMS.txt
```

The `.bin` is internally a U2P container but is deliberately not named `.u2p`.
Its ROM slot is empty and its patch record is in TEMPLATE state, so the updater
will refuse to unlock or erase flash even if somebody renames and runs it.

To test the exact end-user path, temporarily place the approved ROM in
`release/supercpu.dos.2.04.bin` and run:

```bat
release\make-updater.bat
```

The resulting personalized `.u2p`, its hash sidecar, and the local ROM are
ignored by Git and must not be redistributed.

## Recovery Note

Middle-button recovery reconfigures the FPGA. Disconnect the USB-Blaster/JTAG
cable before testing it because a connected programmer can interfere with that
reconfiguration. Normal restoration uses the official Ultimate-II+ 3.15a
updater; deep Bank-0 recovery is documented in
[`docs/u2plus-bank0-recovery.md`](../../../docs/u2plus-bank0-recovery.md).

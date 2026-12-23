# Ultimate-II+ Bank 0 Deep Recovery

This runbook records the hardware-tested procedure used on September 26,
2026 to restore a damaged Ultimate-II+ recovery bank without overwriting the
working Ultimate SuperCPU image in Bank 1.

This is an emergency procedure. If holding the middle cartridge button at
power-on already opens the Ultimate-II+ Recovery menu, Bank 0 is healthy and
the normal recovery instructions in [BUILDING.md](../BUILDING.md#recovery-to-stock-ultimate-firmware)
are sufficient.

## Safety

- Use only an original Cyclone IV Ultimate-II+ (`EP4CE22F17C8`). Do not use
  these files on an Ultimate-II+L or Ultimate 64.
- Use a stable power supply. Do not disconnect power or JTAG while flash is
  being erased or written.
- The procedure intentionally writes Bank 0. It is therefore more dangerous
  than the normal SuperCPU updater, which writes Bank 1 only.
- At the updater prompts, answer **Yes** to `Flash Recovery?` and **No** to
  `Flash Runtime?`. Answering Yes to the second prompt overwrites Bank 1.
- Stop if any artifact hash, U2P header value, JTAG device, DDR verification,
  or on-screen prompt differs from this document.

## Exact recovery release

The successful recovery source was the last published U2+ updater found with
an active `Flash Recovery?` operation:

| Field | Value |
|---|---|
| GitHub repository | `markusC64/1541ultimate2` |
| Release | [`3.1d_171224+_v2`](https://github.com/markusC64/1541ultimate2/releases/tag/3.1d_20171224%2B_v2) |
| Git tag | `3.1d_20171224+_v2` |
| Tagged commit | `61e007d2f1813f9f020c0dc3ae8dfa805e01f74e` |
| Published | 2018-02-10 |
| Asset | `3.1d_171224._v2.u2p` |
| Size | `2,606,132` bytes |
| SHA-256 | `46B04D15B7EE1F1ED79B15F1C6E36CA2AC62269BDD18236133EA4ACF8892D35A` |

Direct asset URL:

```text
https://github.com/markusC64/1541ultimate2/releases/download/3.1d_20171224%2B_v2/3.1d_171224._v2.u2p
```

Do not substitute firmware 3.2 or a newer normal updater. Official commit
[`127fb6a2`](https://github.com/GideonZ/1541ultimate/commit/127fb6a2250919a27bf06401b8e88b9d3d536266)
commented out the Bank-0 recovery prompt and writes on 2018-01-20. Its parent,
[`6d372163`](https://github.com/GideonZ/1541ultimate/commit/6d3721633be1e357a61ac4c35672aecb1e033d9c),
is the final official source revision with that path active, but no matching
published binary was found. The 3.1d-v2 asset above is the newest published,
byte-authenticated recovery-enabled updater found during the repair.

The two Bank-0 images were also located and hashed inside that exact U2P:

| Embedded image | U2P offset | Length | SHA-256 |
|---|---:|---:|---|
| `recovery.app` | `0x1C879C` | `0x58470` (361,584) | `9FC8D8AA74305A2237723D2B4FF65E043501472C134F2D4F7F2EB2D1BC799B82` |
| `ultimate_recovery.swp` | `0x220C0C` | `0x57B0E` (359,182) | `A959FF17C7A5E65B9D0B3BCC60D6DCF2CA6904A28E93CC8DF1FA2278480F0245` |

The embedded `recovery.app` header specifies load address `0x00000000`,
payload length `0x00058464`, and entry point `0x00000230`.

## Required tools and files

- Quartus Lite 18.1, including the Nios II EDS.
- An Altera-compatible USB-Blaster.
- The exact `.u2p` asset above.
- A source-era volatile recovery SOF and parked DDR loader built from the tag
  above, or the locally archived hardware-tested pair:

```text
ultimate_recovery_diag.sof
  size:   728256 bytes
  SHA256: 7803B9FB42F768814D363E46C5CDE0E806B109A28AB4ED1B81F47CF6CF422F89

primary_diag.elf
  size:   28668 bytes
  SHA256: 01E9C641EC217A809CD3E75B24F633C6C92047C46182B5964E0C5CD83F5C3665
```

On the project workstation these files are retained in the ignored local
fallback directory `known_good/u2plus-bank0-recovery/`. See
[Rebuilding the volatile harness](#rebuilding-the-volatile-harness) when they
are unavailable.

## Prepare the exact updater ELF

The U2P file starts with three little-endian 32-bit words. For this release
they must be:

```text
load address : 0x03000000
payload size : 0x0027C428 (2,606,120 bytes)
entry point  : 0x03000230
```

From PowerShell, verify and extract the payload:

```powershell
$u2p = Resolve-Path .\3.1d_171224._v2.u2p
$expected = '46B04D15B7EE1F1ED79B15F1C6E36CA2AC62269BDD18236133EA4ACF8892D35A'

if ((Get-Item $u2p).Length -ne 2606132) { throw 'Wrong U2P size' }
if ((Get-FileHash -Algorithm SHA256 $u2p).Hash -ne $expected) {
    throw 'Wrong U2P hash'
}

$raw = [IO.File]::ReadAllBytes($u2p)
$load = [BitConverter]::ToUInt32($raw, 0)
$length = [BitConverter]::ToUInt32($raw, 4)
$entry = [BitConverter]::ToUInt32($raw, 8)
if ($load -ne 0x03000000 -or $length -ne 0x0027C428 -or
    $entry -ne 0x03000230 -or $raw.Length -ne (12 + $length)) {
    throw 'Unexpected U2P header'
}

$payload = [byte[]]::new($length)
[Array]::Copy($raw, 12, $payload, 0, $length)
[IO.File]::WriteAllBytes((Join-Path $PWD 'payload.bin'), $payload)
```

Open the **Nios II Command Shell 18.1**, change to that directory, and wrap
the payload as a loadable Nios ELF:

```sh
nios2-elf-objcopy -I binary -O elf32-littlenios2 -B nios2 --rename-section .data=.text,alloc,load,code,contents payload.bin updater-payload.o
nios2-elf-ld -Ttext=0x03000000 -e 0x03000230 -o updater-payload.elf updater-payload.o
nios2-elf-objcopy -O binary --only-section=.text updater-payload.elf updater-roundtrip.bin
nios2-elf-readelf -h -l updater-payload.elf
```

Back in PowerShell, verify that the round trip did not change one byte:

```powershell
Get-FileHash -Algorithm SHA256 .\payload.bin, .\updater-roundtrip.bin, .\updater-payload.elf
```

Expected with the Quartus 18.1 tools used for the repair:

```text
payload.bin          AA812640E602E01331A483E8C10BE763DB5C6EB09A503E777614571592E20192
updater-roundtrip.bin AA812640E602E01331A483E8C10BE763DB5C6EB09A503E777614571592E20192
updater-payload.elf  591D839037BA51CD157470A6D918366C40BA6A73D337B366196F6A877E79DC46
```

`readelf` must show one `LOAD` segment at `0x03000000`, file size
`0x0027C428`, and entry point `0x03000230`.

## Restore Bank 0

Run these commands from the **Nios II Command Shell 18.1**. Adjust only the
cable name and file paths.

1. Power on the Commodore with stable power and connect the USB-Blaster.
2. Confirm the expected FPGA is the only target:

```sh
jtagconfig
```

The chain must contain `EP4CE22` (Quartus may display the compatible family
string `10CL025(Y|Z)/EP3C25/EP4CE22`).

3. Configure the source-era recovery harness in volatile FPGA SRAM:

```sh
quartus_pgm -c "USB-Blaster [USB-0]" -m JTAG -o "p;ultimate_recovery_diag.sof"
```

4. Start the parked DDR calibration loader and wait at least eight seconds:

```sh
nios2-download -g primary_diag.elf
```

5. Load, verify, and start the exact published updater in one command:

```sh
nios2-download -g updater-payload.elf
```

Do not use GDB to assign `$pc` manually. During the successful repair, that
method placed the debug PC on the preceding `ret` instruction and faulted at
`0x00000140`. The command above must finish with:

```text
Verified OK
Starting processor at address 0x03000230
```

6. Confirm that the screen says `1541 Ultimate II+ Updater` and asks
   `Flash Recovery?`. If the old cartridge screen remains, stop; nothing has
   been written yet.
7. Select **Yes** for `Flash Recovery?`. Do not interrupt power or JTAG while
   it writes the Recovery FPGA at Bank-0 offset `0x000000` and the Recovery
   Application at `0x080000`.
8. When asked `Flash Runtime?`, select **No**. This preserves the Ultimate
   SuperCPU installation in Bank 1.
9. The updater should select Bank 1 and return to Ultimate SuperCPU 128 mode.

## Acceptance test

1. Power off the Commodore.
2. Disconnect the USB-Blaster completely.
3. Hold the cartridge's **middle** button while applying power.
4. Keep it held until the `Ultimate-II+ Recovery` screen appears.
5. Confirm that the screen is stable and its controls respond normally.
6. Power off and boot normally. Ultimate SuperCPU from Bank 1 should still
   start.

Both tests passed after the documented repair. A connected JTAG cable can
interfere with FPGA reconfiguration, so the disconnected cold test is required.

## Rebuilding the volatile harness

The successful harness was built from tag `3.1d_20171224+_v2` with Quartus
Lite 18.1. Its purpose is deliberately narrow: select Bank 0, calibrate DDR2,
then park the Nios so JTAG can inject the authenticated updater.

The local source checkout used these changes:

1. Add `-DVOLATILE_RECOVERY_TEST=1` to
   `target/software/nios2_loader1/Makefile`.
2. In `software/portable/nios/ddr2_calibrator.c`, when both `RECOVERY` and
   `VOLATILE_RECOVERY_TEST` are defined, force `REMOTE_FLASHSEL_0`, pulse
   `REMOTE_FLASHSELCK_0/1`, and skip the normal middle-button Bank-1
   reconfiguration.
3. After DDR calibration completes, print a marker and remain in `while (1)`
   instead of loading the resident Bank-0 application.
4. In `target/fpga/u2plus_recovery/ultimate_recovery.qsf`, set the last
   Quartus version to 18.1 and remove the unsupported `SLOT_RSTn` weak pull-up
   assignment used by the old project.

Build the loader first so its `onchip_mem.hex` is embedded in the full fit:

```sh
cd target/software/nios2_loader1
make clean
make
cd ../../fpga/u2plus_recovery
quartus_sh --flow compile ultimate_recovery
```

Require nonnegative timing in every reported setup and hold domain. The
hardware-tested fit had minimum setup slack `+0.381 ns` and minimum hold slack
`+0.138 ns`. Copy `result/primary.elf` and
`output_files/ultimate_recovery.sof` into a named diagnostic directory.

The hashes above identify the exact hardware-tested artifacts. A fresh Quartus
fit may produce a different SOF even from equivalent source. Treat any rebuilt
pair as a new candidate: record its source diff, seed, hashes, and complete
timing result, then validate it as a volatile harness before allowing a Bank-0
write. Never silently substitute it for the archived pair.

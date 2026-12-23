# SuperCPU C64-Mode Qualification Suite

`SCPU64TEST` is the broad C64-mode qualification program for this project. It
runs deterministic tests at both SuperCPU Turbo and Normal speed, records
machine-readable results, then offers destructive and visual tests that need
operator approval.

The stock build is for a C64-compatible host. It does not require or exercise
C128 mode, even when the physical host is a C128 running in C64 mode.

## Running It

Use the PRG directly or the copy in `supercpu128.d81`:

```text
LOAD"SCPU64TEST",8,1
SYS 8192
```

The report pauses before text would scroll. Press and release any key to move
to the next page. Result lines begin with `T-` for Turbo or `N-` for Normal,
followed by the hexadecimal test code and `PASS`, `FAIL`, or `SKIP`.

The interactive choices near the end are deliberately conservative:

| Prompt | Action |
| --- | --- |
| `$2A CROSS-PAGE WORD` | `B` runs a native 16-bit access spanning `$78FF/$7900`; another key skips it |
| Full SuperRAM march | `F` erases and tests every allocated SuperRAM byte; another key skips it |
| Visual galleries | Rate each screen with `P`, `F`, or `S` |
| VSP | `V` runs the bounded VSP test; another key skips it |
| Result file | `Y` writes the complete result image to drive 8 |

Reset or power-cycle after the suite. It restores the state it can, but it
intentionally exercises CIA timers, interrupt vectors, VIC modes, SuperCPU
mapping registers, hidden RAM, and speed controls.

## Safety Notes

The `$2A` test can hard-hang a broken 65816 address path because software
cannot time out halfway through an instruction.

The full SuperRAM march is destructive. It overwrites every allocated
SuperRAM byte with several patterns and does not preserve existing contents.

VSP deliberately changes `$D011` during a badline. It is bounded to roughly
ten seconds and runs at Normal speed, but VSP is a known stress case for real
VIC-II DRAM timing. Run it only when that risk is acceptable.

The visual gallery uses `$8400-$8FFF`, `$A000-$BFFF`, and Color RAM. Run it
after saving anything important.

## Test Codes

### CPU And Memory

| Code | Test |
| --- | --- |
| `$10` | Legacy 65816 native-mode test |
| `$11` | Legacy 16-bit packed-BCD ADC |
| `$12` | Native accumulator/index widths, transfers, and XBA |
| `$13` | Direct-page relocation |
| `$14` | Native stack, TCS/TSC, and PEA |
| `$15` | JSL/RTL |
| `$16` | MVN |
| `$17` | MVP |
| `$18` | Mario-loader-style ASL/direct-page and ROL-A loop |
| `$19` | TSB, TRB, and STZ |
| `$1A` | Native 16-bit packed-BCD ADC and SBC |
| `$1B` | 24-bit long load/store to SuperRAM |
| `$20` | Legacy processor-port and memory-map test |
| `$21` | Every RAM byte under BASIC ROM |
| `$22` | Every RAM byte under the `$D000-$DFFF` I/O/character-ROM window |
| `$23` | RAM under KERNAL ROM; `$FFFA-$FFFF` are preserved as live NMI/reset/IRQ vectors |
| `$24` | All eight `$00/$01` PLA combinations |
| `$25` | Self-modifying code and fetch-cache coherence |
| `$26` | SuperCPU hardware-register enable/disable gate |
| `$27` | Complete `$D200-$D3FF` private SRAM aperture, excluding live allocation registers |
| `$28` | All enhanced `$D0B3` optimization selectors and readbacks |
| `$29` | Legacy `$D074-$D077` optimization selectors |
| `$2A` | Native 16-bit access spanning `$78FF/$7900` |

### SuperRAM

| Code | Test |
| --- | --- |
| `$30` | Legacy non-destructive SuperRAM page test |
| `$31` | Allocation-register sanity |
| `$32` | Sparse test of every allocated page |
| `$33` | Walking-one and walking-zero data patterns |
| `$34` | Bank/page alias detection |
| `$35` | Cross-bank boundary access |
| `$36` | SuperRAM MVN transfer |
| `$3F` | Optional destructive all-byte march |

### VIC-II

| Code | Test |
| --- | --- |
| `$40` | Legacy Color RAM test |
| `$41` | Every Color RAM location with all 16 low-nibble values |
| `$42` | Raster movement and raster bit 8 |
| `$43` | VIC mode-control register combinations |
| `$44` | Sprite register read/write behavior |
| `$45` | All eight sprite fetches and collision bits |
| `$46` | VIC sprite fetch from RAM under `$D000` |
| `$47` | Cycle-positioned badline versus border timing |
| `$48` | Physical VIC visibility for every SuperCPU optimization selector |
| `$50` | Legacy VIC raster IRQ and `$D019` write-one-to-clear |
| `$51` | Legacy four-bank VIC fetch test |
| `$52` | Standard-text visual |
| `$53` | Multicolor-text visual |
| `$54` | Extended-color-text visual |
| `$55` | Hires-bitmap visual |
| `$56` | Multicolor-bitmap visual |
| `$57` | Illegal VIC-mode visual |
| `$58` | Eight-sprite visual |
| `$59` | Expanded and multicolor-sprite visual |
| `$5A` | Sprite priority and collision visual |
| `$5B` | Raster sprite-multiplex visual |
| `$5C` | Guarded VSP visual |

### CIA And Interrupts

| Code | Test |
| --- | --- |
| `$60` | Legacy Timer A and ICR clear-on-read |
| `$61` | Legacy Timer B cascade from Timer A |
| `$62` | CIA Timer A continuous mode |
| `$63` | CIA Timer A one-shot mode |
| `$64` | CIA ICR mask behavior |
| `$65` | C64 KERNAL IRQ-vector delivery |
| `$66` | C64 KERNAL NMI-vector delivery |
| `$67` | TOD packed-BCD snapshot |
| `$68` | CIA2 port A and DDRA readback |
| `$69` | Native 65816 IRQ entry/return |
| `$6A` | WAI wake by IRQ; skipped unless built with `DANGEROUS=1` |
| `$6B` | Native 65816 NMI entry/return |
| `$6C` | CIA serial/FLAG loopback; skipped without an external fixture |

The legacy timing page also measures the CPU core, host-RAM writes, VIC reads
and writes, CIA reads, processor-port writes, and cycle-positioned badline and
border writes with CIA2 host-clock ticks.

## SEQ Result File

Answer `Y` at the final prompt to create `S64FULL2.BIN` as a sequential file
on device 8. The `@0:` prefix replaces an older file of the same name. The file
contains exactly 1,280 bytes copied from `$7A00-$7EFF`; it has no PRG load
address. This includes both the extended record and the original legacy page.

Uploading this file is preferable to transcribing the final screen. It retains
per-speed status, raw observations, exact expected/actual values and addresses
for the first sixteen failures, benchmarks, and completion markers.

| File offset | Memory | Meaning |
| --- | --- | --- |
| `$000-$007` | `$7A00-$7A07` | ASCII signature `S64FULL2` |
| `$008` | `$7A08` | Format version, currently 3 |
| `$009` | `$7A09` | Completion marker; `$A5` means the suite reached finalization |
| `$00A-$011` | `$7A0A-$7A11` | First failures and Turbo/Normal pass/fail/skip counts |
| `$012-$017` | `$7A12-$7A17` | Last test code, expected byte, actual byte, and 24-bit address |
| `$018` | `$7A18` | Image length in 256-byte pages, currently 5 |
| `$019-$01A` | `$7A19-$7A1A` | 16-bit additive checksum, excluding these two bytes |
| `$01B` | `$7A1B` | Number of stored failure records |
| `$040-$0BF` | `$7A40-$7ABF` | Turbo status indexed by test code |
| `$0C0-$13F` | `$7AC0-$7B3F` | Normal status indexed by test code |
| `$140-$1FF` | `$7B40-$7BFF` | Raw observations and timing details |
| `$200-$27F` | `$7C00-$7C7F` | Sixteen eight-byte failure records |
| `$280-$3FF` | `$7C80-$7DFF` | Reserved |
| `$400-$4FF` | `$7E00-$7EFF` | Legacy `SCPU64T1` result page |

Status bytes are `$00` FAIL, `$01` PASS, `$FE` NOT RUN, and `$FF` SKIP. Each
failure record is speed (`0` Turbo, `1` Normal), code, expected, actual,
24-bit address low/mid/high, and marker `$A5`.

Decode an uploaded SEQ file, or a VICE monitor dump with its optional two-byte
`$7A00` load header, with:

```powershell
powershell -ExecutionPolicy Bypass -File tests/tools/decode-scpu64test.ps1 S64FULL2.BIN
```

## Building

From Git Bash:

```sh
cd tests
./build.sh
```

This rebuilds `output/scpu64test.prg` and `output/supercpu128.d81`. An
unattended reference build can define `AUTOMATED=1`; it runs deterministic
tests but skips key waits, the destructive march, and visual tests.

Automated builds also skip the native cross-page word test (`$2A`) by
default. Add `-D DANGEROUS=1` only for a dedicated run: a broken target can
halt inside the instruction, and the VICE 3.6.2 development build can crash
in its host process while executing it. The same option enables the true
`WAI` wake test (`$6A`); if IRQ delivery is broken, no software timeout can
resume a CPU sleeping in `WAI`.

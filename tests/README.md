# SCPU128 test programs

Hardware test programs for the SuperCPU 128 replica. Every one loads at
`$2000` and is started with `SYS 8192`.

```
LOAD"VICBANK64",8,1
SYS 8192
```

`basicbench` is BASIC, not machine code, so it loads **without** the `,1`:

```
LOAD"BASICBENCH",8
RUN
```

Dropping the `,1` is what lets one file serve both modes — it relocates to
whichever BASIC start the machine is using, `$0801` on a C64 and `$1C01` on
a C128. It is tokenised with `petcat -w2`, BASIC 2.0 keywords only, which
BASIC 7.0 also understands. RUN/STOP aborts it.

```
tests/          64tass.exe, c1541.exe, petcat.exe, build.sh
tests/src/      .asm, .inc, .bas sources
tests/output/   built .prg files and supercpu128.d81
```

`./build.sh` assembles everything and rebuilds `output/supercpu128.d81`.

## Naming

| Suffix | Runs in |
| --- | --- |
| `*64` | C64 mode only |
| `*128` | C128 mode only |
| none | either mode |

The suffix is about what the program *needs*, not where it happens to have
been tried. A program that touches the processor port at `$01`, `$DD00`
banking or the C64 KERNAL's IRQ handler at `$EA31` is C64-only. One that
needs the VDC or the 8502's C128 banking is C128-only.

## Output must not scroll

**This is the rule that matters when adding a test.** Results are read off
a CRT and photographed, so anything that scrolls off the top before the
camera comes out is worthless.

`common.inc` handles it: every routine that emits a newline counts it, and
at 20 lines the program stops, prints a prompt and waits for a key. Use
`prl`, `prl_ok`, `prl_bad` and `newline` rather than sending `#13` to
`CHROUT` yourself — the line counter drifts otherwise and a page will
scroll after all.

Tests that produce a *picture* rather than text (sprites, a raster split, a
Mandelbrot) hold it until a key is pressed instead of counting lines.

## The programs

| Program | Mode | What it exercises |
| --- | --- | --- |
| `vicbank64` | C64 | RAM under the `$D000-$DFFF` I/O window, chargen-on-read, per-bank signatures, `$DD00` bank select |
| `raster64` | C64 | raster counter and bit 8, raster IRQ rate, `$D019` write-1-to-clear, and a held two-colour split |
| `sprite64` | C64 | eight sprites with pointer and data fetch, sprite-sprite and sprite-background collision, expansion and multicolour registers |
| `mdsync64` | C64 | Metal Dust's intro raster-phase search (bank 0 `$080A-$0848`) byte for byte, with a CIA2 NMI deadman and elapsed-frame readout; pass A after `STA $D07A` as the game does it, pass B at switch speed |
| `protovision64` | C64 | Metal Dust's Protovision/G*P intro extracted whole: its code reassembled byte-exact from a captured RAM image (verified by `tools/extract_protovision.py`), data blocks as `.binary` slices, and a launcher with five entries — as loaded; after a 20 MHz in-place re-mirror of `$1000-$5FFF`; that re-mirror with the host at 2 MHz; and two probes that take the VIC over after three seconds to show whether the screen text (ROM charset) or the intro's own glyphs reached host RAM. Builds only when the image is present under `temp/reference/`; the `.prg` is ignored by git. Loads at `$080A` with no BASIC line (BASIC's post-LOAD relink would otherwise overwrite the code): `LOAD"PROTOVISION64",8,1` then `SYS 8192` |
| `superram` | either | SuperRAM allocation registers, banked long addressing, bank aliasing, and that bank `$00` stays intact |
| `sieve` | either | Sieve of Eratosthenes, the BYTE benchmark: 8190 flags, 10 passes, 1899 primes, at 1 MHz or 20 MHz. **SPACE aborts** |
| `mandel128` | C128 | 80-column Mandelbrot through the VDC editor path, at 1 MHz or 20 MHz, timed. **SPACE aborts** |
| `breakout128` | C128 | joystick Breakout in 65816 native mode with the playfield living in SuperRAM. 40 columns, **port 2**, RUN/STOP quits |
| `supermon64` | C64 | Supermon 816, a 65816 ML monitor. Imported. **`LOAD"SUPERMON64",8,1` then `RUN`** |
| `supermon128` | C128 | the same monitor ported to C128 mode; **80 columns** via the VDC. **`LOAD"SUPERMON128",8,1` then `RUN`** |
| `boing128` | C128 | the bouncing checkered ball, 40-column multicolour bitmap, texture table in SuperRAM. **RUN/STOP quits** |
| `basic816` | either | a small BASIC interpreter whose program text and variables live in SuperRAM |
| `superbasic64` | C64 | a wedge adding `!` commands to Commodore BASIC for SuperCPU RAM, speed and cross-bank calls. **`SYS 49152`** |
| `basicbench` | either | BASIC speed: empty loop, float multiply, string building. **LOAD without `,1`** |
| `scpu64test` | C64 | comprehensive dual-speed 65816, memory, SuperRAM, VIC, CIA, IRQ, visual-mode, VSP, and timing qualification; can export all results as a SEQ file |

`scpu64test` has its full run procedure, safety notes, test-code table, and
machine-readable result format in [SCPU64TEST.md](SCPU64TEST.md).

### Why these

`vicbank64` targets the hardest thing in the memory map. A bitmap in VIC
bank 1 or 3 lives partly under the I/O window, where the CPU only reaches
it with I/O banked out while the VIC always fetches RAM. On an accelerator
those writes have to reach the *real* machine's DRAM, and when they do not
the symptom is a picture whose top half is right and whose bottom half is
stale.

`mandel128` is a benchmark with a control: run it at both speeds and the
two pictures must be **identical**. A difference means the fast path is
dropping or reordering writes, which a timing number alone would hide.

At 1 MHz it takes minutes — three software 16x16 multiplies per iteration,
up to 16 iterations, 1920 times — so **SPACE abandons a run**, polled every
eight columns. Polling every pixel would have skewed the very thing being
measured.

`sieve` is the BYTE magazine benchmark, unchanged in size and pass count
since 1983, so its numbers can be compared against decades of published
results for stock machines and for real SuperCPUs rather than only against
our own earlier runs. It is also mostly memory access over a range far
larger than any cache, so it measures sustained throughput rather than
register-to-register speed. **The prime count is the control**: it must be
1899 at either speed. A wrong count means memory is being lost, and the
time then means nothing.

`superbasic64` is imported from the `supercpubasic` repo (Scott's own) and is
a different approach to the same problem `basic816` solves: rather than
replacing BASIC, it hooks `GONE` and extends the machine's own BASIC with
`!`-prefixed commands: `!B` bank, `!F` fast, `!S` slow, `!L` load, `!P`
cpoke, `!G` go. It loads at `$C000` and installs with `SYS 49152`, after
which normal BASIC can reach SuperCPU RAM.

The prefix is `!` rather than upstream's `@` because **JiffyDOS claims `@`**
for its own disk commands, and a wedge hooking `GONE` would see those first.

`!G` calls machine code in the bank `!B` last selected:

```
!B 3
!G 8192        calls $03:2000
```

**The target must end in `RTL`, not `RTS`** — reaching another bank makes it
a long call, and an `RTS` would pop two bytes of a three-byte return address
and return into the *target's* bank. Nothing can check for that, so it is
worth knowing before writing the routine.

Worth having both: the wedge is the practical way to use SuperRAM from BASIC,
while `basic816` is the one that puts SuperRAM under sustained irregular load
for testing. It builds unmodified with the same 64tass already in `tests/`,
and brings its own `macros.asm` alongside.

`boing128` draws the ball by table lookup rather than by geometry. At
startup it builds a 3200-byte texture table in SuperRAM — one byte per pixel
of the ball's bounding box, longitude in the low nibble and latitude in the
high — and every frame is then

```
colour = ((longitude + angle) EOR latitude) AND 1
```

which is the whole checkerboard. Rotation is an *add*, which is what lets it
spin at 50fps on a machine with no multiply. A second SuperRAM region holds a
clean copy of the background bitmap, so erasing is a copy-back of the previous
bounding box rather than redrawing the grid. Both regions are read every
frame, so this is SuperRAM on the hot path.

It uses VIC bank 1 (bitmap `$6000`, attributes `$4400`) because the program
itself occupies `$2000`, and switches the MMU to `$3E` so that area is RAM
rather than BASIC ROM. There is no drop shadow: multicolour bitmap gives four
colours and grey, red, white and purple are already spent on the background,
the ball and the grid.

`basic816` is the most demanding memory test here, and deliberately so. An
interpreter is nothing but pointer chasing: every character of every line is
fetched through a long pointer, the same bytes are re-read on each pass of a
loop, and the access pattern is irregular in a way no block copy is. Program
text lives at `$02:0000` and variables at `$02:8000`; the interpreter runs
from bank `$00` and never copies the program down to it. Editing a line moves
the text with `MVN`/`MVP` whose source and destination banks are both `$02`.

It interprets source rather than tokens — no tokeniser, no detokeniser, and
`LIST` is trivial. That makes it slower and therefore a *better* memory test,
since every keyword is re-matched out of SuperRAM on every execution.

`PEEK` and `POKE` always name their bank explicitly, and there is exactly one
form of each:

```
POKE 3,$2000,23       write 23 to bank 3, address $2000
A=PEEK(2,$2000)       read bank 2, address $2000
```

```
LOAD "PROG"[,8]       SAVE "PROG"[,8]
```

KERNAL `LOAD`/`SAVE` cannot be used — both take a 16-bit address and work
within one bank, and the program text is in bank `$02` — so these go through
`OPEN`/`CHRIN`/`CHROUT` a byte at a time, exactly as the monitor's `I`/`E` do.
The saved form is the in-memory form with a PRG header in front, which means
**a program saved here is not loadable by the machine's own BASIC**: it is
BASIC816's format, not Commodore's.

The usual Commodore device I/O is there as well:

```
OPEN <lf>[,<device>[,<secondary>[,<name>]]]     CLOSE <lf>
PRINT# <lf>[,<items>]   INPUT# <lf>,<var>...   GET# <lf>,<var>
```

`OPEN`/`CLOSE` wrap the KERNAL, `PRINT#` reuses the ordinary `PRINT` code with
the output channel pointed at the file, and `INPUT#`/`GET#` reuse the
`DATA`/`READ` field parsing. `PRINT#`, `INPUT#` and `GET#` are written with the
`#` attached (they are recognised as forms of `PRINT`, `INPUT` and `GET`). So a
file round-trip is just:

```
10 OPEN 2,8,2,"DATA,S,W" : PRINT#2,"HELLO" : PRINT#2,42 : CLOSE 2
20 OPEN 2,8,2,"DATA,S,R" : INPUT#2,A$ : INPUT#2,N : CLOSE 2
```

`BLOAD` and `BSAVE` move a raw block to or from any SuperRAM bank. The syntax
is the C128's, except `B` names a full SuperRAM bank rather than only `0`/`1`:

```
BLOAD "name" [,U<unit>] [,B<bank>] [,P<addr>]
BSAVE "name" [,U<unit>] [,B<bank>] ,P<start> TO P<end>
```

`BSAVE` writes a two-byte PRG header (the start address) and then the bytes
`[start, end)` — the end is exclusive, as on the C128. `BLOAD` loads to the
file's own header address unless `P` overrides it. They reuse the same
byte-at-a-time `OPEN`/`CHRIN`/`CHROUT` path as `LOAD`/`SAVE`, so `B` can be any
bank the pointer can reach — including `$02` (interpreter), `$03` (program) or
`$04` (variables). Nothing stops you loading into live interpreter state;
that is the hazard and the point. Plain `BSAVE` over an existing file fails
like the C128's `FILE EXISTS`; prefix the name with `@:` to replace it.

Line editing is the KERNAL's, not ours. Input goes through `CHRIN`, so the
machine's own screen editor is in charge — cursor keys, INST/DEL, and
cursoring up to a `LIST`ed line, changing a character and pressing RETURN to
replace it. That last one is how BASIC is actually edited on these machines,
and none of it is implemented here.

`SYS` reaches machine code anywhere in the address space, with the three
register values optional and defaulting to zero:

```
SYS 4,8192,1,0,0      call $04:2000 with A=1, X=0, Y=0
SYS 0,$C000           call $00:C000 with A, X and Y zero
```

**The target must end in `RTL`, not `RTS`.** Naming a bank makes the call a
long one, which pushes a three-byte return address; an `RTS` would pop two of
them and return into the *target's* bank at whatever the low two bytes happen
to form. That is the one place the 24-bit reach costs the caller a different
convention, and it is not something the interpreter can check.

Subroutines can be named. `SUB <name>` is a label — executing it is a no-op,
so a line falls straight through it — and `GOSUB <name>` (or `GOTO <name>`)
jumps to the matching `SUB`:

```
10 GOSUB GREET
20 END
30 SUB GREET
40 PRINT "HELLO"
50 RETURN
```

The name is the whole identifier, up to 16 characters — `FOO` and `FOOBAR`
are different subroutines, unlike the two-significant-character rule for
variables. `RETURN` works exactly as it does for a numbered `GOSUB` (it
resumes on the line after the call), and the target is found by scanning the
program for its `SUB` line the same way a numbered `GOTO` scans for a line
number — no symbol table, in keeping with the rest of the interpreter. A name
that no `SUB` defines is an `?UNDEF'D STATEMENT`, and `SUB` (like every
keyword here) is now reserved: a variable may not be named `SUB`.

The string functions are the BASIC 7.0 set: `LEN`, `ASC`, `CHR$`, `LEFT$`,
`RIGHT$`, `MID$`, `STR$`, `VAL`, `INSTR`, and the hexadecimal pair `HEX$` /
`DEC`. `INSTR(a$,b$[,start])` returns the 1-based position of `b$` in `a$` at
or after `start` (1 by default), or 0. `HEX$(n)` gives four upper-case hex
digits of a 16-bit value and `DEC(h$)` reads one back, so `DEC("D020")` is
`53280` — `DEC` builds its result as a binary float, whose exponent makes the
×16 per digit exact across the full unsigned range. `MID$` exists only as a
function, not yet as the assignment statement `MID$(a$,i,n)=b$`.

`JOY(port)` reads a joystick — `JOY(1)` or `JOY(2)` — returning the direction
as BASIC 7.0 does: 0 centred, 1 up, then clockwise through 8 (up-left), with
128 added when the fire button is held. The read holds interrupts off so the
keyboard scan cannot corrupt it.

The Commodore reserved variables are there: `ST` is the KERNAL I/O status
byte, `TI` is the jiffy clock (60ths of a second, kept ticking by the KERNAL
interrupt), and `TI$` is that clock formatted as `"HHMMSS"`. `ST` and `TI` are
read-only; assigning to `TI$` (e.g. `TI$="000000"`) sets the clock. `TI` is
read as a 24-bit jiffy count converted to a float, so it stays exact well past
16 bits.

The numeric functions are `ABS`, `SGN`, `INT` (floor, toward −∞), `SQR`, `SIN`,
`COS`, `TAN`, `ATN`, `LOG` (natural), `EXP`, and `RND`. They run on the same
5-byte float engine, which is Commodore's format exactly, so results match to
the printed precision. The transcendentals range-reduce and then sum a Taylor
or atanh series term by term — each term is the last one times a value divided
by a small integer — so there are no coefficient tables, only a handful of
constants. Accuracy is about nine digits (validated against libm in
`scratchpad/mathgen.py`). `SQR` is Newton's iteration; `RND` is a 32-bit
xorshift, where `RND(x<0)` reseeds from the argument and `RND(x>=0)` advances.
`LOG` of a non-positive number and `SQR` of a negative one give
`?ILLEGAL QUANTITY`.

`MOVE` block-copies memory between any two SuperRAM banks:

```
MOVE <srcbank>,<srcaddr>,<destbank>,<destaddr>,<count>
```

It copies `count` bytes through long pointers, ascending, so an overlapping
move where the destination is above the source within one bank will smear —
the caller's problem, as on the bare machine. Because it is `count` reads and
writes across arbitrary banks with no KERNAL in the loop, it is one of the
better SuperRAM exercises here.

## Graphics

There is a BASIC 7.0-style bitmap graphics set on the VIC-II (the VDC 80-column
side is not emulated, so it is not attempted). The bitmap lives in VIC bank 1
of host bank `$00` — bitmap at `$6000`, colour matrix at `$4400` — which is
free RAM once the interpreter has copied itself up to bank `$02`.

```
GRAPHIC <mode>[,<clear>]      mode 0 = text, 1 = hires, 3 = multicolour
COLOR <source>,<colour>       source 0 bg, 1 fg, 2 mc1, 3 mc2, 4 border
DRAW <source>,<x>,<y>[TO <x>,<y>]...   a dot, or a connected line/polyline
BOX <source>,<x1>,<y1>,<x2>,<y2>[,<fill>]
CIRCLE <source>,<xc>,<yc>,<radius>[,<fill>]
```

`CHAR` stamps text into the bitmap:

```
CHAR <source>,<column>,<row>,<string>[,<reverse>]
```

It positions by character cell — `column` 0–39, `row` 0–24 — and draws each
character's glyph from the RAM character set (the same one `CHARDEF` edits, so a
redefined glyph shows here too; the ROM set is copied down on first use). The
colour source picks the cell's foreground colour, and `reverse` (1) inverts the
glyphs. As with everything on the bitmap the colour is per 8×8 cell, so the
text is cell-aligned rather than free pixel positioning.

There is no split screen: in a graphics mode the text screen is simply not
shown, and `GRAPHIC 0` brings it back. As in BASIC 7.0 the drawing colour is a
*source*, not a raw colour — `0` is the background (so it erases), `1` is the
foreground, and `2`/`3` are the extra multicolour colours; the actual colours
behind those sources are set with `COLOR`. Hires is 320×200 with one colour
pair per 8×8 cell; multicolour is 160×200 with four colours. Since the whole
bitmap is host bank `$00` reached through long pointers, and a filled shape is
thousands of plotted pixels, drawing is itself a sustained SuperRAM workout.
Lines are Bresenham, circles are the midpoint algorithm; a fill draws the
shape as horizontal spans. `DRAW` is BASIC 7.0's dot-and-line command — a
single coordinate plots a point, `TO` extends it into a line or polyline —
so it covers what you might call `DOT` and `LINE`.

There are hardware sprites too, in the same VIC bank as the bitmap, so they
overlay it — use them in a `GRAPHIC` mode:

```
SPRITE <n>[,<on>[,<colour>[,<priority>[,<xexp>[,<yexp>[,<mode>]]]]]]
MOVSPR <n>,<x>,<y>
SPRCOLOR <mc1>,<mc2>
```

Sprites are numbered 1–8 as in BASIC 7.0 (VIC hardware 0–7). Each sprite's
63-byte shape is a block at `$4000 + (n-1)*64` in host bank `$00` — `POKE` it
there, or `READ` it from `DATA` — and `SPRITE` sets the matching pointer.
`MOVSPR` takes raw VIC coordinates (the visible screen is roughly x 24–320,
y 50–250). `SPRCOLOR` sets the two multicolour colours shared by all
multicolour-mode sprites.

## DATA, READ and RESTORE

```
DATA <constant>[,<constant>...]
READ <var>[,<var>...]
RESTORE [<line>]
```

`READ` walks the `DATA` statements in line order, numeric items into numeric
variables and strings (quoted or unquoted) into string variables; reading past
the last item is `?OUT OF DATA`. `RESTORE` with no argument rewinds to the
first `DATA`; `RESTORE <line>` re-aims the reader at the first `DATA` at or
after that line — the BASIC 7.0 extension — which makes it easy to keep several
independent tables in one program. The reader walks the program text directly
rather than building a separate table, in keeping with the rest of the
interpreter, and `RUN`, `CLR` and `NEW` all rewind it.

## Renumbering

```
RENUMBER [<newstart>[,<increment>[,<oldstart>]]]
```

`RENUMBER` renumbers the program (defaults: start 10, step 10) and — the part
that matters — rewrites every `GOTO`, `GOSUB`, `THEN` and `RESTORE` line-number
target to match, so the program still runs. `<oldstart>` renumbers only from
that line on, leaving earlier lines alone. Because the program is stored as
source rather than tokens, a target number's text can grow or shrink (`40` to
`1015`), so `RENUMBER` rebuilds the whole program in a scratch bank and copies
it back; it skips number-like text inside strings and `REM`s, and leaves named
`GOSUB`/`GOTO` targets (`SUB` labels) untouched. It is a direct-mode command.

## Redefining characters

```
CHARDEF <screencode>,<row0>,<row1>,...,<row7>
```

`CHARDEF` redefines one text character's 8×8 cell — the screen (character-
generator) code as on the MEGA65, then the eight row bytes, hex or decimal.
The first `CHARDEF` copies the ROM upper-case character set down to RAM at
`$3000` (in the text VIC bank) and repoints the VIC there, so every other
character keeps its normal shape; after that it just writes the eight bytes
into the cell. Because the character set is global, redefining, say, the code
for `Z` changes every `Z` on the screen. The copy has to bank the character
ROM in over the I/O registers, so `CHARDEF` disables interrupts across it.

A two-argument form of POKE that took the bank from a 24-bit constant was written and
then removed. The bank was not part of the value — it was a side effect of
parsing a literal — so `POKE $20100+0,65` parsed the literal, evaluated the
right-hand side, which reset the bank to 0, and wrote to bank `$00` instead.
Silently, and depending on which operand came first. On a machine whose
purpose is testing SuperRAM, a poke that quietly goes to the wrong bank is
indistinguishable from the fault you are hunting.

The interpreter now executes from SuperRAM bank `$02`, so its image is no
longer confined below `$4000` (it currently reaches about `$4200`). Only the
direct page still has to sit below `$4000` — it lives in bank `$00`, where in
C128 mode the default bank has RAM only up to `$3FFF`, so anything above would
be ROM on a C128 and RAM on a C64 and would work on exactly one of them. The
direct page is at `$3F80`; the bank-`$00` copy of the image above it is dead
once the boot copy into bank `$02` has run.

`breakout128` is a different kind of test from the rest. A game runs the
CPU flat out inside a frame-locked loop and mixes SuperRAM access with host
screen writes at high rate, so a dropped or reordered write shows up as a
brick that will not die or a ball that tunnels through the paddle — failure
modes a pass/fail test never produces. The live playfield is at `$02:1000`
and is read and cleared with `LDA`/`STA long,X`; there is no copy in bank
`$00`, so bank `$02` is load-bearing rather than merely exercised. Without a
SuperCPU the level reads back as garbage, which is the correct outcome for a
SuperCPU test program but worth knowing before assuming the game is broken.

Both monitors gained two disk commands that the upstream build does not
have:

```
I $20000 8 "picture"        import a file to bank 2, offset $0000
E $20000 $20100 8 "dump"    export that range back to drive 8
```

They use `OPEN`/`CHRIN`/`CHROUT` a byte at a time rather than KERNAL `LOAD`
and `SAVE`, because both of those take a 16-bit address and work within one
bank — neither can reach SuperRAM at all, and moving a block in and out of
bank `$02` is most of the reason for having the commands here. `E` writes the
two-byte PRG header and `I` skips it, so a range exported from one address
can be imported to another and the round trip is faithful; a file written by
`E` also loads as an ordinary PRG.

`supermon64` is imported rather than written here — Supermon 816 from the
`scpu-emu` repo, © BCS Technology Limited under a BSD-style licence whose
notice is retained in the source. Two mechanical changes were needed: the
rename for the `64` suffix rule, and nine `.endrept` terminators changed to
`.next` because the 64tass bundled here is V1.53 while upstream builds with
a newer one. That change is verified rather than assumed — the `.prg` built
here is **byte-identical** to the prebuilt `17-SUPERMON816.prg` upstream, so
the conversion is provably syntax-only. It needs `--m65816 --cbm-prg` on the
command line since it sets no `.cpu` directive; `build.sh` passes them.

It is a BASIC-stub program at `$0801`, so it is one of the two assembly
programs here **not** started with `SYS 8192`.

`supermon128` is that monitor ported to C128 mode. Only the console and
banking shim differs — the monitor core is untouched. Banking moves from the
`$01` processor port to the MMU at `$FF00` (`$3E` for RAM-with-I/O, `$00`
for bank 15 around KERNAL calls), the stub moves to `$1C01`, and exit returns
to the C128 warm start at `$4003`.

Run the machine in **80 columns** and it appears on the VDC — output goes
through `CHROUT` to the screen editor, so the 80-column display needs no code
of its own.

Its origin moved to `$1E00`, and that one matters on *this* design: the
firmware uses host RAM at `$0B00-$0BFF` and `$1300-$1BFF` for its 8502
hand-off workspace in C128 mode, and the C64 build's `$0A00` origin would sit
on top of both.

One known gap: the C64 build clears the editor's quote-mode flag at `$D4`
around every `CHROUT`, or a printed quote leaves the rest of a listing in
reverse video. The C128 flag is elsewhere and I did not want to write to a
zero-page address from memory, so `QTSW` in the shim is `0` and the
workaround is off. If a listing containing a quote turns the screen to
garbage, that is the cause and it is a one-line fix.

`superram` is deliberately non-destructive — every byte is saved and put
back — so it can be run on a machine with real work in memory.

## Adding one

Start from an existing program: they all share the same shape, `.include
"common.inc"`, and the save/restore discipline. `common.inc` also carries
`print_dec`, `print_dec_tenths`, `div_by` and `read_jiffy`, so a new
benchmark does not need its own copy of any of them.

BASIC tests are welcome too — write `.bas`, add the name to `BASPROGS` in
`build.sh`, and stick to BASIC 2.0 keywords if it should run in both modes. Restore every register you
disturb, especially interrupt enables and collision latches, or the *next*
test will report a fault that is really yours.

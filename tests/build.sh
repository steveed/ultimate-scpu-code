#!/bin/sh
# Assemble the SCPU128 test programs and pack them into a D81.
#
# Layout:
#   tests/            64tass.exe, c1541.exe, petcat.exe and this script
#   tests/src/        .asm, .inc and .bas sources
#   tests/output/     built .prg files and supercpu128.d81
#
# Naming convention:
#   *64.asm   C64 mode only
#   *128.asm  C128 mode only
#   no suffix runs in either mode
#
# Assembly programs load at $2000 and start with SYS 8192.  BASIC programs
# are LOADed WITHOUT ",1" so they relocate to whichever BASIC start the
# machine is using.

set -e
cd "$(dirname "$0")"

TASS=./64tass.exe
C1541=./c1541.exe
PETCAT=./petcat.exe
SRC=src
OUT=output
DISK=$OUT/supercpu128.d81

# Assembled here. scpu64test is the C64-mode qualification image and is kept
# reproducible alongside the focused diagnostics.
PROGS="scpu64test vicstress64 vicbank64 raster64 sprite64 mdsync64 superram sieve mandel128 breakout128 boing128 basic816 superbasic64"

# Tokenised with petcat rather than assembled.
BASPROGS="basicbench ramver"

# Metal Dust's intro, extracted.  Its data blocks are .binary slices of a
# captured RAM image that lives under temp/ and is not part of the
# repository, so it is built only when that image is present.  The built
# .prg contains the game's data and is ignored by git; do not commit it.
MD_IMAGE=../temp/reference/2026-09-10-metaldust-intro/ram0-frozen-intro.bin
EXTRACTED=""
[ -f "$MD_IMAGE" ] && EXTRACTED="protovision64"

# Imported 65816 sources that set no .cpu directive of their own and so
# need the CPU selected on the command line.  Supermon also has a BASIC
# stub at $0801 rather than loading at $2000, hence --cbm-prg.
TASSPROGS="supermon64 supermon128"

mkdir -p "$OUT"

for p in $PROGS; do
    printf '%-12s ' "$p"
    # -I so .include "common.inc" resolves from src/ rather than the cwd
    $TASS -I "$SRC" -o "$OUT/$p.prg" "$SRC/$p.asm" 2>&1 |
        grep -E "^(Error messages|Memory range)" | tr '\n' ' '
    echo
done

for p in $TASSPROGS; do
    printf '%-12s ' "$p"
    $TASS --quiet --m65816 --cbm-prg -I "$SRC" -o "$OUT/$p.prg" "$SRC/$p.asm" 2>&1 |
        grep -E "^Error messages" | tr '
' ' '
    echo "assembled"
done

for p in $EXTRACTED; do
    printf '%-12s ' "$p"
    $TASS -I "$SRC" -o "$OUT/$p.prg" "$SRC/$p.asm" 2>&1 |
        grep -E "^(Error messages|Memory range)" | tr '\n' ' '
    echo
    # Prove the extracted code still matches the image it came from.
    if command -v python >/dev/null 2>&1; then
        python tools/extract_protovision.py verify "$MD_IMAGE" "$OUT/$p.prg"
    fi
done

for p in $BASPROGS; do
    printf '%-12s ' "$p"
    $PETCAT -w2 -o "$OUT/$p.prg" -- "$SRC/$p.bas" >/dev/null 2>&1
    echo "tokenised"
done

# Rebuild the image from scratch so a removed program cannot linger on it.
rm -f "$DISK"
$C1541 -format "supercpu128,01" d81 "$DISK" >/dev/null

for p in $PROGS $TASSPROGS $BASPROGS $EXTRACTED; do
    [ -f "$OUT/$p.prg" ] || continue
    # The on-disk name is upper case, which is what a C64/C128 LOAD sees.
    UPPER=$(echo "$p" | tr 'a-z' 'A-Z')
    $C1541 -attach "$DISK" -write "$OUT/$p.prg" "$UPPER" >/dev/null
done

echo
echo "$DISK:"
$C1541 -attach "$DISK" -dir

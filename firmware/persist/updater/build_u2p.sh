#!/usr/bin/env bash
#
# build_u2p.sh -- reproducible build of the ROM-free SCPU128 updater template.
#
# Produces release/ultimate-scpu128-template.bin by building the stock Ultimate-II+ updater closure
# (from a pinned 1541ultimate-upstream checkout) with our two payloads swapped in and our
# minimal do_update() that drives the stock flash_buffer() write path. The file is a U2P
# container with a zero-filled ROM slot, deliberately named .bin until make-updater.bat
# injects an approved user-supplied ROM. No hardware is touched and no flash is written.
#
# Usage:
#   build_u2p.sh <bootfpga.swp> <appl-template.blob> [upstream_dir]
#     <bootfpga.swp> : SuperCPU128 runtime bitstream, byte-swapped (.swp), UNPADDED source
#     <appl-template.blob> : application blob (firmware + 128K ZERO ROM), UNPADDED source
#     [upstream_dir] : path to the 1541ultimate-upstream checkout (default: $UPSTREAM or sibling)
#   env NIOSBIN : nios2-elf toolchain bin dir (default: Quartus 18.1 lite path)
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"      # firmware/persist/updater
PERSIST="$(cd "$HERE/.." && pwd)"          # firmware/persist
REPO="$(cd "$HERE/../../.." && pwd)"       # repo root

BOOTFPGA="${1:?usage: build_u2p.sh <bootfpga.swp> <appl-template.blob> [upstream_dir]}"
APPL="${2:?usage: build_u2p.sh <bootfpga.swp> <appl-template.blob> [upstream_dir]}"
UPSTREAM="${3:-${UPSTREAM:-$REPO/../1541ultimate-upstream}}"
NIOSBIN="${NIOSBIN:-/c/intelFPGA_lite/18.1/nios2eds/bin/gnu/H-x86_64-mingw32/bin}"

UPSTREAM="$(cd "$UPSTREAM" && pwd)"
export PATH="$NIOSBIN:$PATH"
command -v nios2-elf-gcc >/dev/null || { echo "ERROR: nios2-elf-gcc not on PATH (set NIOSBIN)"; exit 1; }

WORK="$PERSIST/result"                      # gitignored build/output area
REL="$REPO/release"
DST="${SCPU_INSTALLER_DST:-$UPSTREAM/target/u2plus/nios/scpu128_installer}"
mkdir -p "$WORK" "$REL" "$DST"

# Intel's Windows Nios II shell is Cygwin-based, while `python`, GNU Make, Git,
# and the Nios tools are commonly native Windows executables. Convert paths for
# that combination; Git Bash also provides cygpath, and POSIX hosts continue to
# use their native paths.
native_path()
{
    if command -v cygpath >/dev/null 2>&1; then
        cygpath -am "$1"
    else
        printf '%s\n' "$1"
    fi
}

BOOTFPGA_PY="$(native_path "$BOOTFPGA")"
APPL_PY="$(native_path "$APPL")"
BOOTPAD_PY="$(native_path "$WORK/scpu128-bootfpga.pad")"
APPLPAD_PY="$(native_path "$WORK/scpu128-appl.pad")"
DST_NATIVE="$(native_path "$DST")"

echo ">> [1/6] page-pad payloads (0xFF up to whole 256-byte pages)"
python - "$BOOTFPGA_PY" "$BOOTPAD_PY" 0x0C0000 <<'PY'
import sys
src,dst,region=sys.argv[1],sys.argv[2],int(sys.argv[3],16)
b=open(src,'rb').read(); p=b+b'\xff'*((-len(b))%256)
assert len(p)<=region, f"padded {len(p)} exceeds region {region:#x}"
open(dst,'wb').write(p); print(f"   bootfpga {len(b)} -> {len(p)} (region {region:#x})")
PY
python - "$APPL_PY" "$APPLPAD_PY" 0x140000 <<'PY'
import sys
src,dst,region=sys.argv[1],sys.argv[2],int(sys.argv[3],16)
b=open(src,'rb').read(); p=b+b'\xff'*((-len(b))%256)
assert len(p)<=region, f"padded {len(p)} exceeds region {region:#x}"
open(dst,'wb').write(p); print(f"   appl     {len(b)} -> {len(p)} (region {region:#x})")
PY

echo ">> [2/6] generate scpu_payload_info.h from padded artifacts"
gcc -std=c99 -Wall -Wextra -Werror -I"$PERSIST" "$HERE/gen_payload_info.c" "$PERSIST/u2p_manifest.c" -o "$WORK/gen_payload_info"
"$WORK/gen_payload_info" "$WORK/scpu_payload_info.h" "$WORK/scpu128-bootfpga.pad" "$WORK/scpu128-appl.pad"

echo ">> [3/6] stage installer target into pinned upstream tree"
stage_copy()
{
    # Cygwin sed -i can leave a replacement file with a restrictive Windows ACL.
    # Unlink each known staging file first so repeated builds remain writable.
    rm -f "$2"
    cp "$1" "$2"
}
stage_copy "$HERE/installer.mk"          "$DST/Makefile"
stage_copy "$HERE/update.cc"             "$DST/scpu_install.cc"
stage_copy "$HERE/update_binaries.s"     "$DST/scpu_binaries.s"
stage_copy "$HERE/preflight.c"           "$DST/preflight.c"
stage_copy "$HERE/preflight.h"           "$DST/preflight.h"
stage_copy "$HERE/rom_patch.c"           "$DST/rom_patch.c"
stage_copy "$HERE/rom_patch.h"           "$DST/rom_patch.h"
stage_copy "$PERSIST/u2p_manifest.c"     "$DST/u2p_manifest.c"
stage_copy "$PERSIST/u2p_manifest.h"     "$DST/u2p_manifest.h"
stage_copy "$WORK/scpu_payload_info.h"   "$DST/scpu_payload_info.h"
stage_copy "$UPSTREAM/target/u2plus/nios/updater/linker.x" "$DST/linker.x"
stage_copy "$WORK/scpu128-bootfpga.pad"  "$DST/scpu128-bootfpga.pad"
stage_copy "$WORK/scpu128-appl.pad"      "$DST/scpu128-appl.pad"
# preflight.c's shared-CRC include is flattened for the staged (single-dir) build
sed -i 's|#include "../u2p_manifest.h"|#include "u2p_manifest.h"|' "$DST/preflight.c"

echo ">> [4/6] build"
make -C "$DST_NATIVE" clean >/dev/null 2>&1 || true
make -C "$DST_NATIVE" >/dev/null
test -f "$DST/result/scpu_install.app" || { echo "ERROR: build produced no .app"; exit 1; }

echo ">> [5/6] package release/"
cp "$DST/result/scpu_install.app" "$REL/ultimate-scpu128-template.bin"
cp "$DST/result/scpu_install.elf" "$WORK/ultimate-scpu128.elf"
nios2-elf-objdump -d "$DST_NATIVE/result/scpu_install.elf" > "$WORK/ultimate-scpu128.dis"

template_sha=$(sha256sum "$REL/ultimate-scpu128-template.bin" | awk '{print $1}')

# Build the no-toolchain end-user kit. The injector is bound to this exact template
# hash, so mixing files from different releases fails before any output is written.
sed "s/__TEMPLATE_SHA256__/$template_sha/g" "$HERE/make-updater.ps1.in" > "$REL/make-updater.ps1"
# These release files are checksum-authenticated byte-for-byte. Normalize the
# generated copies so a Windows checkout cannot perturb the public manifest.
sed 's/\r$//' "$HERE/make-updater.bat" > "$REL/make-updater.bat"
sed 's/\r$//' "$HERE/release-readme.txt" > "$REL/README.txt"
rm -f "$REL/ultimate-scpu128.u2p" \
      "$REL/ultimate-scpu128.u2p.sha256" \
      "$REL/INSTALL.txt" \
      "$REL/BUILD-INFO.txt"

( cd "$REL" && sha256sum \
    ultimate-scpu128-template.bin \
    make-updater.bat \
    make-updater.ps1 \
    README.txt > SHA256SUMS.txt )

echo ">> [6/6] intermediates in (gitignored) firmware/persist/result/:"
ls -1 "$WORK" | sed 's/^/     /'
echo
echo "DONE. release/ contents:"
ls -1 "$REL" | sed 's/^/     /'
echo "template sha256: $template_sha"

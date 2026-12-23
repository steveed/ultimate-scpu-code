# Vendored upstream build tools (provenance)

Host build tools copied from the exact tagged 1541ultimate sources (whitespace-
normalized as documented below; no token/logic change), used to prepare SCPU128
payloads and the ROM-free updater template.

- Source: https://github.com/GideonZ/1541ultimate
- Tag: `v3.15a` (peeled commit `dddd29b25d64c79d3a8cab95d8b86e1f8cafb816`, "Bump
  version to 3.15a") — the exact source of the stock 3.15a firmware on the target
  UII+ rev D. (master is NOT 3.15a; it is a divergent release line.)
- License: GNU GPL v3 (upstream `LICENSE.txt`).
- Vendored source files:
  - `hex2bin.c`  (upstream `tools/hex2bin.c`) — Intel-HEX -> binary; `-r` emits the
    `.u2p` format-0 record stream ({load,length,start} LE + payload padded to 4);
    `-F <family> -P <product>` prepends the format-1 (`.cfw`) header.
  - `swap.c`     (upstream `tools/swap.c`) — per-byte bit-reversal for Altera `.rbf`
    -> `.swp` (SPI/AS bit order) before flashing.

These helpers are vendored so their algorithms and provenance stay pinned. The complete
updater build is not self-contained in this directory: maintainers build it against the
separate upstream checkout and commit recorded in ../../../BUILDING.md. Do not modify;
re-sync only by re-copying from the same tag and updating this file.

## Integrity + modifications

Upstream SHA-256 (files exactly as in the tagged tree, before any local change):
- `hex2bin.c`: `e45911a8f7255d70e2837766a245032e45fad82ceebb7af77efc79e9e6de3c84`
- `swap.c`:    `6e4bb697cf29a07778384125b75d85ff7aa703ffc8304d9c06d051ff27dad1b3`

The only local change from upstream is **whitespace normalization** — trailing
whitespace removed, and "space before tab" in leading indentation collapsed to tabs so
`git diff --check` is clean. The files are otherwise byte-for-byte the tagged upstream
and semantically identical (no token/logic change). Re-verify by re-copying from
`v3.15a` and comparing after the same normalization (strip trailing whitespace; collapse
leading `space+tab` runs to tabs).

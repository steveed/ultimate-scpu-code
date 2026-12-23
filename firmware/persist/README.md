# Persistent Flash Payload

The Bank-1 APPL slot at flash offset `0x0C0000` carries a bounded,
multi-segment `SCP1` manifest. The power-on loader validates it, copies the
runtime to on-chip RAM at `0x00000000`, copies the 128 KiB ROM to DDR at
`0x04F00000`, and then transfers control to the runtime.

## Host Tools

- `u2p_manifest.{c,h}`: portable manifest parser, policy validator, and CRC32.
- `pack_app.c`: creates a manifest from `<destination>:<file>` segments.
- `verify_app.c`: validates an APPL blob against the target policy.
- `test_manifest.c`: malformed-input and policy regression tests.
- `test_tools.py`: process-level packer/verifier tests.
- `tools/swap.c`: creates the byte-swapped BOOTFPGA payload.

## Updater

`updater/` builds the fail-closed Bank-1 installer and ROM-free release kit.
The distributed APPL template contains the runtime plus a zero-filled ROM slot.
An end user's Windows host script authenticates and injects their legal ROM,
updates the required CRCs, and emits a self-contained `.u2p`. The cartridge
updater itself does not read an external ROM from USB.

See [updater/README.md](updater/README.md) for component details and
[BUILDING.md](../../BUILDING.md) for the complete build/install procedure.

## Tests

From a shell with native `gcc`, `make`, and Python available:

```sh
make clean all check
```

This runs manifest, preflight, patch-record, and process-level tool tests. It
does not touch hardware.

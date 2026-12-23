#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "usage: $0 GENERATION_ID QSYS_SYNTHESIS_DIR" >&2
    exit 2
fi

fixed_id="$1"
synthesis_dir="$2"
qip="$synthesis_dir/ultimate_scpu_nios.qip"
sysid="$synthesis_dir/submodules/ultimate_scpu_nios_sysid.v"
debuginfo="$synthesis_dir/ultimate_scpu_nios.debuginfo"

if [[ ! "$fixed_id" =~ ^[0-9]+$ ]]; then
    echo "ERROR: invalid fixed Qsys generation ID: $fixed_id" >&2
    exit 1
fi

for file in "$qip" "$sysid" "$debuginfo"; do
    if [[ ! -f "$file" ]]; then
        echo "ERROR: expected Qsys output is missing: $file" >&2
        exit 1
    fi
done

current_id="$(sed -n -E 's/.*GENERATION_ID ([0-9]+).*/\1/p' "$qip")"
if [[ ! "$current_id" =~ ^[0-9]+$ ]]; then
    echo "ERROR: could not read the generated Qsys ID from $qip" >&2
    exit 1
fi

qip_count="$(grep -o "$current_id" "$qip" | wc -l | tr -d '[:space:]')"
sysid_count="$(grep -o "$current_id" "$sysid" | wc -l | tr -d '[:space:]')"
debug_count="$(grep -o "$current_id" "$debuginfo" | wc -l | tr -d '[:space:]')"
if [[ "$qip_count" != "1" || "$sysid_count" != "1" || "$debug_count" -lt 1 ]]; then
    echo "ERROR: unexpected Qsys ID occurrence counts: qip=$qip_count sysid=$sysid_count debug=$debug_count" >&2
    exit 1
fi

for file in "$qip" "$sysid" "$debuginfo"; do
    sed -i "s/$current_id/$fixed_id/g" "$file"
done

grep -q "GENERATION_ID $fixed_id" "$qip"
grep -q "address ? $fixed_id :" "$sysid"
if grep -q "$current_id" "$qip" "$sysid" "$debuginfo" &&
   [[ "$current_id" != "$fixed_id" ]]; then
    echo "ERROR: generated Qsys ID was not fully normalized" >&2
    exit 1
fi

echo "Pinned Qsys generation ID $current_id -> $fixed_id"

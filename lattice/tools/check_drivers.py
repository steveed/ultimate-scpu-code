"""Fail unless the packed bitstream drives exactly the allowed pins and every
other pin named in the .lpf is configured as an input.

Reads the unpacked .bit, not the design's own reports. The pre-pack config is
used only to recognise decoder aliases on the top edge (see below)."""
import json, re, sys

DB = "/usr/share/trellis/database/ECP5/LFE5U-25F/iodb.json"

unpacked, prepack, lpf, allowed = sys.argv[1:]
ALLOWED = set(open(allowed).read().split())
site = {s: n for n, s in re.findall(r'LOCATE COMP "([^"]+)" SITE "(\w+)"', open(lpf).read())}
db = json.load(open(DB))
pads = {(v["row"], v["col"], v["pio"]): b for b, v in db["packages"]["CABGA256"].items()}
vref = {pads.get((m["row"], m["col"], m["pio"])) for m in db["pio_metadata"]
        if m.get("function", "").startswith("VREF1_")} - {None}


def entries(path):
    tile = None
    for line in open(path):
        if line.startswith(".tile "):
            tile = line.split()[1]
        m = re.match(r"enum: PIO([A-D])\.BASE_TYPE (\w+)", line)
        if m:
            yield tile, m[1], m[2]


def pad(tile, pio):
    """Pad whose settings live in this tile, or None if there is none."""
    row, col, kind = re.match(r"\w+?_R(\d+)C(\d+):(\w+)", tile).groups()
    row, col = int(row), int(col)
    k = re.search(r"(PIO|PIC)([TBLR])(\d)", kind)   # also EFBn_PICBn
    if k is None:                       # MIB_CIB_LR: third row of a side group
        return pads.get((row - 2, col, pio))
    side, n = k[2], int(k[3])
    if side in "TB":                    # column n holds PIOA (0) or PIOB (1)
        if pio != "AB"[n]:
            return None
        return pads.get((0 if side == "T" else row, col - n, pio))
    return pads.get((row - n, col, pio))


before = set(entries(prepack))
driven, inputs, bad = set(), set(), []
ref, drive_bits = set(), set()
for tile, pio, base in entries(unpacked):
    b = pad(tile, pio)
    if b is None:
        # One tile's bits can also decode as the PIO it does not contain. Only
        # accept that if the router never asked for it.
        if ":PIOT1" in tile and pio == "A" and (tile, pio, base) not in before:
            continue
        bad.append(f"unmapped {tile} PIO{pio} {base}")
        continue
    # nextpnr turns a bank's VREF pin into a reference input by setting an output
    # mode in the first of the pad's two tiles only. The bits that switch the
    # output on are in the other one, PICR0 (A, B) or PICR2/MIB_CIB (C, D).
    if b in vref and ":PICR1" in tile and base.startswith("OUTPUT_SSTL"):
        ref.add(b)
        continue
    if b in vref:
        drive_bits.add(b)
    (inputs if base.startswith("INPUT") else driven).add(site.get(b, "ball " + b))

print("driven:", ", ".join(sorted(driven)))
bad += ["not allowed to drive " + n for n in sorted(driven - ALLOWED)]
bad += ["expected driver missing: " + n for n in sorted(ALLOWED - driven)]
bad += ["not configured as input: " + n for n in sorted(set(site.values()) - ALLOWED - inputs)]
bad += [f"VREF pin {b} has its driver on" for b in sorted(ref & drive_bits)]
print("reference inputs:", ", ".join(sorted(ref)) or "none")
print("inputs:", len(inputs - driven))
print("\n".join(bad) if bad else "OK")
sys.exit(1 if bad else 0)

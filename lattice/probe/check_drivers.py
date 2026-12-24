"""Fail unless the packed bitstream drives exactly the allowed pins and every
other pin named in the .lpf is configured as an input.

Reads the unpacked .bit, not the design's own reports. The pre-pack config is
used only to recognise decoder aliases on the top edge (see below)."""
import json, re, sys

ALLOWED = {"SLOT_BUFFER_EN", "SLOT_DRV_RST", "IEC_ATN_O", "IEC_DATA_O", "IEC_CLOCK_O",
           "IEC_RESET_O", "IEC_SRQ_O", "SPEAKER_ENABLE", "ULPI_RESET", "ETH_RESETn",
           "SDRAM_CKE", "FLASH_CSn", "LED_DISKn", "LED_CARTn", "LED_SDACTn", "LED_MOTORn"}
DB = "/usr/share/trellis/database/ECP5/LFE5U-25F/iodb.json"

unpacked, prepack, lpf = sys.argv[1:]
site = {s: n for n, s in re.findall(r'LOCATE COMP "([^"]+)" SITE "(\w+)"', open(lpf).read())}
pads = {(v["row"], v["col"], v["pio"]): b
        for b, v in json.load(open(DB))["packages"]["CABGA256"].items()}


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
for tile, pio, base in entries(unpacked):
    b = pad(tile, pio)
    if b is None:
        # One tile's bits can also decode as the PIO it does not contain. Only
        # accept that if the router never asked for it.
        if ":PIOT1" in tile and pio == "A" and (tile, pio, base) not in before:
            continue
        bad.append(f"unmapped {tile} PIO{pio} {base}")
        continue
    (inputs if base.startswith("INPUT") else driven).add(site.get(b, "ball " + b))

print("driven:", ", ".join(sorted(driven)))
bad += ["not allowed to drive " + n for n in sorted(driven - ALLOWED)]
bad += ["expected driver missing: " + n for n in sorted(ALLOWED - driven)]
bad += ["not configured as input: " + n for n in sorted(set(site.values()) - ALLOWED - inputs)]
print("inputs:", len(inputs - driven))
print("\n".join(bad) if bad else "OK")
sys.exit(1 if bad else 0)

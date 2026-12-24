"""nextpnr --pre-place script: keep every pin_mux LUT beside the pad it feeds.

nextpnr gives paths to pins no weight at all, so these would end up anywhere."""
import json, os

package = json.load(open("/usr/share/trellis/database/ECP5/LFE5U-25F/iodb.json"))["packages"]["CABGA256"]
site = {}
for line in open(os.environ["PINS_LPF"]):
    w = line.split()
    if w[:2] == ["LOCATE", "COMP"]:
        site[w[2].strip('"')] = w[4].strip('"')

placed = 0
for name, cell in ctx.cells:
    if cell.type != "TRELLIS_IO":
        continue
    for port in "IT":
        try:
            net = cell.ports[port].net
        except (KeyError, IndexError):          # an input-only pad
            continue
        if net is None or net.driver.cell is None or "i_pin_lut" not in net.driver.cell.name:
            continue
        pad = package[site[cell.ports["B"].net.name]]
        region = f"pin_{placed}"
        ctx.createRectangularRegion(region, max(pad["col"] - 5, 1), max(pad["row"] - 5, 1),
                                    min(pad["col"] + 5, 71), min(pad["row"] + 5, 49))
        ctx.constrainCellToRegion(net.driver.cell.name, region)
        placed += 1
print(f"place_pins: {placed} gates placed beside their pads")
assert placed == int(os.environ["PINS_COUNT"]), placed

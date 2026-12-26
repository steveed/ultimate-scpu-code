"""Tell nextpnr which registers have two clocks to reach each other.

nextpnr has no multicycle constraint. This puts the registers that SLOW in the
rules file matches on a second global buffer of the same clock. With that one
constrained to half the rate, paths among them get two clocks while paths to and
from all others keep one. Both buffers run at the full rate, so the logic is
unchanged. Both are made here, side by side: left to itself, nextpnr feeds the
second from the first, which makes its clock late. check_timing.py checks that.
Usage: split_clock.py in.json design.v rules.py clock-net new-net > out.json
Constrain clock-net_main and new-net in the LPF."""
import json, re, sys
from registers import top_module, name_all

path, verilog, rules, clock, new = sys.argv[1:]
ns = {}
exec(open(rules).read(), ns)
slow = re.compile(ns["SLOW"])
data, top = top_module(path)
old = top["netnames"][clock]["bits"][0]
used = [n["bits"] for n in (*top["netnames"].values(), *top["ports"].values())]
used += [bits for c in top["cells"].values() for bits in c["connections"].values()]
bit = 1 + max(b for bits in used for b in bits if isinstance(b, int))
main = bit + 1
names, moved, ports = name_all(top, verilog), 0, 0
LOGIC = {"TRELLIS_FF", "DP16KD", "TRELLIS_DPR16X4", "MULT18X18D"}
for cell, info in top["cells"].items():
    pins = info["connections"]
    if info["type"] == "TRELLIS_FF" and pins["CLK"] == [old] and slow.search(names[cell]):
        pins["CLK"] = [bit]
        moved += 1
    for port in ns.get("SLOW_MEMORY_PORTS", []):
        if info["type"] == "DP16KD" and re.search(port[0], cell) and pins[port[1]] == [old]:
            pins[port[1]] = [bit]
            ports += 1
    if info["type"] in LOGIC:       # clock generators stay on the source
        for pin, bits in pins.items():
            if bits == [old]:
                pins[pin] = [main]
if not moved or ports < len(ns.get("SLOW_MEMORY_PORTS", [])):
    sys.exit("the rules match nothing; have names changed?")
for net, out in ((new, bit), (clock + "_main", main)):
    top["netnames"][net] = {"hide_name": 0, "bits": [out], "attributes": {}}
    top["cells"][net + "_buffer"] = {
        "hide_name": 0, "type": "DCCA", "parameters": {}, "attributes": {},
        "port_directions": {"CLKI": "input", "CE": "input", "CLKO": "output"},
        "connections": {"CLKI": [old], "CE": ["1"], "CLKO": [out]}}
json.dump(data, sys.stdout)
print(f"{moved} registers and {ports} memory ports moved to {new}", file=sys.stderr)

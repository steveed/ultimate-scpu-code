"""Names for the registers of a synthesised netlist (see name_registers.py)."""
import json, re


def top_module(path):
    data = json.load(open(path))
    return data, next(m for m in data["modules"].values() if m.get("attributes", {}).get("top"))


def name_all(module, verilog):
    """{cell: name}: the name name_registers.py gave it or, if optimisation removed
    that, module:name after the line of the Verilog it came from."""
    origin, inside = [""], ""
    for line in open(verilog):
        m = re.match(r"module (\w+)", line)
        inside = m[1] if m else inside
        m = re.match(r"\s*(\w+) <= ", line)
        origin.append(f"{inside}:{m[1]}" if m else "")
    known = {}
    for name, net in module["netnames"].items():
        if re.search(r"(_reg|\bn\d+_q)$", name):
            for i, bit in enumerate(net["bits"]):
                known.setdefault(bit, f"{name}[{i}]")
    names = {}
    for cell, info in module["cells"].items():
        if info["type"] != "TRELLIS_FF":
            continue
        names[cell] = known.get(info["connections"]["Q"][0]) or cell
        if names[cell] == cell:
            for first, last in re.findall(r"\.v:(\d+)\.\d+-(\d+)\.", info["attributes"].get("src", "")):
                found = {x for x in origin[int(first):int(last) + 1] if x}
                if len(found) == 1:
                    names[cell] = found.pop()
                    break
    return names

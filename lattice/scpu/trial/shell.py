"""Wrap a module so that it can be placed on its own: registers on every input
and output, fed from one pin and folded into another, so only the module's own
paths are measured. Usage: shell.py design.v module > shell.v"""
import re, sys

text = open(sys.argv[1]).read()
name = sys.argv[2]
ports = re.search(rf"module {name}\s*\((.*?)\);", text, re.S)[1]
ports = [(d, n, int(w or 0) + 1) for d, w, n in
         re.findall(r"(input|output)\s+(?:wire\s+|reg\s+)?(?:\[(\d+):0\]\s*)?(\w+)", ports)
         if n != "clock"]
print("module shell(input clock, input si, output so);")
pins, chain, folded = [".clock(clock)"], "si", []
for direction, n, w in ports:
    if direction == "input":
        print(f"reg [{w}:0] sh_{n}; reg [{w-1}:0] {n}_reg;")
        print(f"always @(posedge clock) begin\n  sh_{n} <= {{sh_{n}, {chain}}};\nend")
        print(f"always @(posedge clock) begin\n  {n}_reg <= sh_{n};\nend")
        pins.append(f".{n}({n}_reg)")
        chain = f"sh_{n}[{w}]"
    else:
        print(f"wire [{w-1}:0] w_{n}; reg [{w-1}:0] {n}_q_reg; reg x_{n};")
        print(f"always @(posedge clock) begin\n  {n}_q_reg <= w_{n};\nend")
        print(f"always @(posedge clock) begin\n  x_{n} <= ^{n}_q_reg;\nend")
        pins.append(f".{n}(w_{n})")
        folded.append(f"x_{n}")
print("reg so_reg; assign so = so_reg;")
print(f"always @(posedge clock) begin\n  so_reg <= ^{{{','.join(folded)}}};\nend")
print(f"{name} u({', '.join(pins)});\nendmodule")

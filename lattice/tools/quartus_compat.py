"""Copy a Quartus source with the few things changed that GHDL and yosys cannot
take: "when others => null" in the 65816's combinational processes, which
Quartus does not turn into latches because every choice is covered, and the
Cyclone memory block type. Usage: quartus_compat.py in.vhd > out.vhd"""
import re, sys

D = "(others => '-')"
# {file: {which "when others => null": what it leaves unassigned}}; the rest are
# in clocked processes, where keeping the value is right.
OTHERS = {
    "AddrGen": {0: f"NewAAL <= {D};", 1: f"NewAAH <= {D};"},
    "ALU": {0: f"IntR8 <= {D}; IntR16 <= {D};", 1: f"CO <= '-'; Result8 <= {D}; Result16 <= {D};"},
    "P65C816": {0: f"NextState <= {D};", 7: f"ADDR_BUS <= {D};"},
}
path = sys.argv[1]
text = open(path, encoding="latin-1").read()
found = list(re.finditer(r"when\s+others\s*=>\s*null;", text))
for i, new in sorted(OTHERS.get(re.sub(r".*/|\.vhd$", "", path), {}).items(), reverse=True):
    assert re.search(new.split()[0] + r"\s*(\([^)]*\))?\s*<=", text[:found[i].start()][-400:]), f"{path} has changed"
    text = text[:found[i].start()] + f"when others => {new}" + text[found[i].end():]
text = text.replace('"M9K"', '"block"')
sys.stdout.reconfigure(encoding="latin-1")
sys.stdout.write(text)

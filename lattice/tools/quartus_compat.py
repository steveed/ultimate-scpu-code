"""Copy a Quartus source with the few things changed that GHDL and yosys cannot
take: "when others => null" in the 65816's combinational processes, which
Quartus does not turn into latches because every choice is covered, and the
Cyclone memory block type. Usage: quartus_compat.py in.vhd > out.vhd"""
import re, sys

D = "(others => '-')"
OTHERS = {                      # what each such branch leaves unassigned
    "AddrGen": [f"NewAAL <= {D};", f"NewAAH <= {D};"],
    "ALU": [f"IntR8 <= {D}; IntR16 <= {D};", f"CO <= '-'; Result8 <= {D}; Result16 <= {D};"],
    "P65C816": [f"NextState <= {D};"],
}
path = sys.argv[1]
text = open(path, encoding="latin-1").read()
for new in OTHERS.get(re.sub(r".*/|\.vhd$", "", path), []):
    text, n = re.subn(r"when\s+others\s*=>\s*null;", f"when others => {new}", text, count=1)
    assert n, f"{path} has changed; check its latches"
text = text.replace('"M9K"', '"block"')
sys.stdout.reconfigure(encoding="latin-1")
sys.stdout.write(text)

"""Give the registers in GHDL's Verilog the names of the VHDL signals they hold.

GHDL writes `reg n12_q; ... cpu_ce = n12_q; // (isignal)`, so timing reports and
timing rules would only see numbers. Reads and writes one module at a time."""
import re, sys

for module in re.split(r"(?<=\nendmodule\n)", open(sys.argv[1]).read()):
    names = {}
    for m in re.finditer(r"(?:assign )?\b(\w+) = (n\d+_q); // \(i?signal\)", module):
        names.setdefault(m[2], m[1] + "_reg")
    used = set(names.values())
    if len(used) != len(names) or used & set(re.findall(r"\w+_reg\b", module)):
        sys.exit("register names would clash")
    sys.stdout.write(re.sub(r"\bn\d+_q\b", lambda m: names.get(m[0], m[0]), module))

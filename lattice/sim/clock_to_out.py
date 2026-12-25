"""Give the registers in a VHDL file a clock-to-output delay, for simulation
only, so that a test can shift one clock against another as the board does."""
import re, sys

inside = clocked = False
for line in open(sys.argv[1]):
    if re.search(r"<=.*when (rising|falling)_edge", line):
        line = re.sub(r" when (rising|falling)_edge", r" after 300 ps when \1_edge", line, count=1)
    elif re.match(r"\s*(\w+\s*:\s*)?process\b", line):
        inside, clocked = True, False
    elif re.search(r"end process", line):
        inside = False
    elif inside and re.search(r"if (rising|falling)_edge", line):
        clocked = True
    elif inside and clocked and re.search(r"<=[^;]*;", line) and not line.lstrip().startswith("--"):
        line = re.sub(r"(<=[^;]*);", r"\1 after 300 ps;", line, count=1)
    print(line, end="")

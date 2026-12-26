"""Turn the firmware binary into bootrom_pkg.vhd."""
import struct, sys

data = open(sys.argv[1], "rb").read()
assert len(data) <= 0xE00, "firmware too large"
words = struct.unpack("<1024I", data.ljust(4096, b"\0"))
print("""library ieee;
use ieee.std_logic_1164.all;

package bootrom_pkg is
    type t_boot_data is array (natural range <>) of std_logic_vector(31 downto 0);
    constant c_bootrom : t_boot_data(0 to 1023) := (""")
for i in range(0, 1024, 8):
    print("        " + ", ".join(f'X"{w:08x}"' for w in words[i:i + 8]) + ("" if i == 1016 else ","))
print("    );\nend package;")

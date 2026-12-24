"""Turn the firmware image into the initial contents of fw_cpu's memory.
usage: image.py firmware.bin > fw_image_pkg.vhd"""
import sys
data = open(sys.argv[1], "rb").read()
SIZE = 32768
assert len(data) <= SIZE, "firmware does not fit"
data += bytes(SIZE - len(data))
print("""library ieee;
use ieee.std_logic_1164.all;
package fw_image_pkg is
    type t_fw_lane is array (0 to 8191) of std_logic_vector(7 downto 0);
    function fw_lane(lane : natural) return t_fw_lane;
end package;
package body fw_image_pkg is
    type t_words is array (0 to 8191) of std_logic_vector(31 downto 0);
    constant c_words : t_words := (""")
words = [f'X"{int.from_bytes(data[i:i+4], "little"):08X}"' for i in range(0, SIZE, 4)]
print(",\n".join(",".join(words[i:i+8]) for i in range(0, len(words), 8)) + ");")
print("""    function fw_lane(lane : natural) return t_fw_lane is
        variable r : t_fw_lane;
    begin
        for i in r'range loop
            r(i) := c_words(i)(8*lane + 7 downto 8*lane);
        end loop;
        return r;
    end function;
end package body;""")

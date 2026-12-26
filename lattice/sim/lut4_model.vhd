library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity LUT4 is
    generic ( INIT : std_logic_vector(15 downto 0) );
    port ( A, B, C, D : in std_logic; Z : out std_logic );
end entity;

-- As the real one: an unknown input does not matter if the output is the same.
architecture model of LUT4 is
begin
    process(all)
        variable i : std_logic_vector(3 downto 0);
        variable r : std_logic;
        variable first : boolean;
    begin
        first := true;
        for n in 0 to 15 loop
            i := std_logic_vector(to_unsigned(n, 4));
            if (is_x(D) or i(3) = to_x01(D)) and (is_x(C) or i(2) = to_x01(C)) and
               (is_x(B) or i(1) = to_x01(B)) and (is_x(A) or i(0) = to_x01(A)) then
                if first then r := INIT(n); elsif r /= INIT(n) then r := 'X'; end if;
                first := false;
            end if;
        end loop;
        Z <= r;
    end process;
end architecture;

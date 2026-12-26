library ieee;
use ieee.std_logic_1164.all;

-- Stand-in for the ECP5 JTAG block: outputs change just after JTCK rises,
-- and JTDI lags JSHIFT by a clock, as measured on the board.
entity JTAGG is
    port (
        JTDO1, JTDO2 : in std_logic;
        JTDI, JTCK, JRTI1, JRTI2, JSHIFT, JUPDATE, JRSTN, JCE1, JCE2 : out std_logic );
end entity;

library ieee;
use ieee.std_logic_1164.all;

package tb_jtag is
    signal tck, tdi, tdo, shift, ce : std_logic := '0';
end package;

library ieee;
use ieee.std_logic_1164.all;
use work.tb_jtag.all;

architecture model of JTAGG is
begin
    JTCK    <= tck;
    JTDI    <= tdi'delayed(1 ns) when rising_edge(tck);
    JSHIFT  <= shift;
    JCE1    <= ce;
    JCE2    <= '0';
    JRTI1   <= '0';
    JRTI2   <= '0';
    JUPDATE <= '0';
    JRSTN   <= '1';
    tdo     <= JTDO1;
end architecture;

-- 4 KB boot memory for the rvlite CPU: the code, then a little RAM for data.
-- One write port (upstream's has two), so it maps to block RAM everywhere.
-- Writes are always whole words; firmware must not store bytes here.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mem_bus_pkg.all;
use work.bootrom_pkg.all;

entity bootrom is
    port (
        clock : in  std_logic;
        reset : in  std_logic;
        ireq  : in  t_bram_req;
        iresp : out t_bram_resp;
        dreq  : in  t_bram_req;
        dresp : out t_bram_resp );
end entity;

architecture rtl of bootrom is
    signal ram : t_boot_data(0 to 1023) := c_bootrom;
begin
    process(clock)
    begin
        if rising_edge(clock) then
            if ireq.ena = '1' then
                iresp.data <= ram(to_integer(ireq.address(11 downto 2)));
            end if;
            if dreq.ena = '1' then
                dresp.data <= ram(to_integer(dreq.address(11 downto 2)));
                if dreq.wen = '1' then
                    ram(to_integer(dreq.address(11 downto 2))) <= dreq.data;
                end if;
            end if;
        end if;
    end process;
end architecture;

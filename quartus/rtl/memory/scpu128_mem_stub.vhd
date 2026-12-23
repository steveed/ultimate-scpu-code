library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.mem_bus_pkg.all;

entity scpu128_mem_stub is
    port (
        clock    : in  std_logic;
        reset    : in  std_logic;
        mem_req  : in  t_mem_req_32;
        mem_resp : out t_mem_resp_32);
end entity;

architecture rtl of scpu128_mem_stub is
    signal resp_i : t_mem_resp_32 := c_mem_resp_32_init;
begin
    mem_resp <= resp_i;

    process(clock)
    begin
        if rising_edge(clock) then
            resp_i <= c_mem_resp_32_init;

            if mem_req.request = '1' then
                resp_i.rack     <= '1';
                resp_i.rack_tag <= mem_req.tag;
                resp_i.dack_tag <= mem_req.tag;
                resp_i.data     <= X"00000000";
            end if;

            if reset = '1' then
                resp_i <= c_mem_resp_32_init;
            end if;
        end if;
    end process;
end architecture;

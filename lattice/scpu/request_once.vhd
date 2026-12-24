-- The SuperCPU core keeps its memory request up for one clock after it is
-- accepted. The Cyclone's DDR2 controller is always busy in that clock and
-- ignores it; memreq_halfrate2 would accept it as a second access, whose data
-- could then be taken for the answer to the core's next read. Hide that clock.
library ieee;
use ieee.std_logic_1164.all;
library work;
use work.mem_bus_pkg.all;

entity request_once is
port (
    clock    : in  std_logic;
    core_req : in  t_mem_req_32;
    mem_req  : out t_mem_req_32;
    mem_resp : in  t_mem_resp_32 );
end entity;

architecture rtl of request_once is
    signal accepted : std_logic := '0';
begin
    process(clock)
    begin
        if rising_edge(clock) then
            accepted <= '0';
            if core_req.request = '1' and accepted = '0' and
               mem_resp.rack = '1' and mem_resp.rack_tag = core_req.tag
            then
                accepted <= '1';
            end if;
        end if;
    end process;

    process(core_req, accepted)
    begin
        mem_req <= core_req;
        mem_req.request <= core_req.request and not accepted;
    end process;
end architecture;

-- RISC-V CPU, boot memory, mailbox and address decoding for the memory test.
-- Separate from the pins and the DDR2 hardware so that it can be simulated.
--
--   10000000  mailbox, 256 words, write only
--   10100000  DDR2 controller registers
--   10200000  free-running cycle counter; reading byte 0 latches the rest
--   10300000  log2 of the number of bytes to test
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mem_bus_pkg.all;
use work.io_bus_pkg.all;

entity memtest_cpu is
    generic ( g_size_log2 : natural := 26 );
    port (
        clock     : in  std_logic;
        reset     : in  std_logic;
        mem_req   : out t_mem_req_32;
        mem_resp  : in  t_mem_resp_32;
        ddr_req   : out t_io_req;
        ddr_resp  : in  t_io_resp;
        status    : in  std_logic_vector(127 downto 0) );
end entity;

architecture rtl of memtest_cpu is
    signal io_req    : t_io_req;
    signal io_resp   : t_io_resp;
    signal loc_resp  : t_io_resp := c_io_resp_init;
    signal sel       : unsigned(1 downto 0);
    signal lane      : natural range 0 to 3;
    signal mbox_we   : std_logic_vector(3 downto 0);
    signal cycles    : unsigned(31 downto 0) := (others => '0');
    signal latched   : unsigned(31 downto 0) := (others => '0');
begin
    i_cpu: entity work.rvlite_wrapper
        generic map ( g_mult => false )
        port map (
            clock => clock, reset => reset, irq_i => '0',
            io_req => io_req, io_resp => io_resp, io_busy => open,
            mem_req => mem_req, mem_resp => mem_resp );

    sel  <= io_req.address(21 downto 20);
    lane <= to_integer(io_req.address(1 downto 0));

    process(io_req, sel)
    begin
        ddr_req <= io_req;
        if sel /= 1 then
            ddr_req.read  <= '0';
            ddr_req.write <= '0';
        end if;
    end process;

    process(io_req, sel, lane)
    begin
        mbox_we <= (others => '0');
        if sel = 0 then
            mbox_we(lane) <= io_req.write;
        end if;
    end process;

    process(clock)
    begin
        if rising_edge(clock) then
            cycles   <= cycles + 1;
            loc_resp <= c_io_resp_init;
            if sel /= 1 then
                loc_resp.ack <= io_req.read or io_req.write;
            end if;
            if io_req.read = '1' then
                if sel = 2 then
                    if lane = 0 then
                        latched       <= cycles;
                        loc_resp.data <= std_logic_vector(cycles(7 downto 0));
                    else
                        loc_resp.data <= std_logic_vector(resize(shift_right(latched, 8*lane), 8));
                    end if;
                elsif sel = 3 and lane = 0 then
                    loc_resp.data <= std_logic_vector(to_unsigned(g_size_log2, 8));
                end if;
            end if;
        end if;
    end process;

    io_resp.ack  <= loc_resp.ack or ddr_resp.ack;
    io_resp.data <= loc_resp.data or ddr_resp.data;
    io_resp.nc   <= '0';

    i_mailbox: entity work.jtag_mailbox
        port map (
            clock => clock, we => mbox_we, address => io_req.address(9 downto 2),
            wdata => io_req.data, status => status );
end architecture;

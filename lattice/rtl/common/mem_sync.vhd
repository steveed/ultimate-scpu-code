-- Start-up sequencer for the ECP5 DDR hardware.
--
-- Once the DDR delay-locked loop has locked, the edge clock is stopped with the
-- loop frozen, and the clock divider and I/O gearing are reset while it stands
-- still, so that all of them leave reset on the same edge. The delay code is
-- then loaded into the DQS block with that block paused. An update request
-- repeats only the last part. One step per 8 clocks of the free-running
-- start_clk, which must not depend on any clock this module stops.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mem_sync is
    port (
        start_clk : in  std_logic;
        rst       : in  std_logic;
        dll_lock  : in  std_logic;
        pll_lock  : in  std_logic;
        update    : in  std_logic;
        pause     : out std_logic := '0';    -- DQSBUFM
        stop      : out std_logic := '0';    -- ECLKSYNCB
        freeze    : out std_logic := '0';    -- DDRDLLA
        uddcntln  : out std_logic := '1';    -- DDRDLLA, low loads the code
        dll_rst   : out std_logic := '1';
        ddr_rst   : out std_logic := '1';    -- CLKDIVF and the I/O gearing
        ready     : out std_logic := '0' );
end entity;

architecture rtl of mem_sync is
    --                                    freeze stop ddr_rst pause uddcntln
    type t_steps is array (natural range <>) of std_logic_vector(4 downto 0);
    constant c_steps : t_steps(0 to 10) := (
        0  => "00001",      -- wait for lock
        1  => "10001",
        2  => "11001",
        3  => "11101",
        4  => "11001",
        5  => "10001",
        6  => "00001",
        7  => "00011",      -- code update starts here
        8  => "00010",
        9  => "00011",
        10 => "00001" );    -- running
    constant c_update : natural := 7;

    signal lock_s : std_logic_vector(1 downto 0) := "00";
    signal step   : natural range 0 to c_steps'high := 0;
    signal count  : unsigned(2 downto 0) := (others => '0');
begin
    process(start_clk, rst)
    begin
        if rst = '1' then
            lock_s  <= "00";
            step    <= 0;
            count   <= (others => '0');
            (freeze, stop, ddr_rst, pause, uddcntln) <= std_logic_vector'("00101");
            dll_rst <= '1';
            ready   <= '0';
        elsif rising_edge(start_clk) then
            lock_s  <= lock_s(0) & (dll_lock and pll_lock);
            dll_rst <= '0';
            (freeze, stop, ddr_rst, pause, uddcntln) <= c_steps(step);

            count <= count + 1;
            if step = 0 and lock_s(1) = '0' then
                count <= (others => '0');
            elsif step = c_steps'high then
                count <= (others => '0');
                -- Only report a lost lock. Starting over stops the memory's clocks
                -- and loses the reads under way, for what may be a single blip.
                ready <= lock_s(1);
                if update = '1' then
                    step  <= c_update;
                end if;
            elsif count = 7 then
                step <= step + 1;
            end if;
        end if;
    end process;
end architecture;

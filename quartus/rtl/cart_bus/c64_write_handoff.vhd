library ieee;
use ieee.std_logic_1164.all;

entity c64_write_handoff is
generic (
    -- phi2_pipe taps for the shortest setting of each delay. The defaults are
    -- the measured ones for a 250 MHz clock_4x, which the times quoted in this
    -- file assume; a tap k acts (k+1) clocks after the raw edge.
    g_tap_d011_write : natural := 7;
    g_tap_rwn_hold   : natural := 3;
    g_tap_bus_hold   : natural := 4 );
port (
    clock_4x      : in  std_logic;
    reset         : in  std_logic;
    enable        : in  std_logic;
    raw_phi2      : in  std_logic;
    write_active  : in  std_logic;
    delay_select  : in  std_logic_vector(1 downto 0);
    d011_pending  : in  std_logic := '0';
    d011_start_select : in std_logic_vector(1 downto 0) := "01";
    d011_addr_early : out std_logic := '0';
    d011_write_early : out std_logic := '0';
    rwn_low_hold  : out std_logic;
    bus_hold      : out std_logic );
end entity;

architecture rtl of c64_write_handoff is
    signal phi2_pipe     : std_logic_vector(11 downto 0) := (others => '0');
    signal write_latched : std_logic := '0';
    signal bus_tap       : std_logic;
    signal rwn_low_hold_i : std_logic := '0';
    signal bus_hold_i     : std_logic := '0';
    signal d011_pending_meta : std_logic := '0';
    signal d011_pending_sync : std_logic := '0';
    signal d011_armed        : std_logic := '0';
    signal d011_rearm_ready  : std_logic := '1';
    signal d011_addr_early_i : std_logic := '0';
    signal d011_write_early_i : std_logic := '0';

    attribute preserve : boolean;
    attribute preserve of phi2_pipe : signal is true;
    attribute preserve of write_latched : signal is true;
    attribute preserve of d011_armed : signal is true;
begin
    -- Raw PHI2 is asynchronous to this phase-locked 250 MHz clock. The first
    -- sample may resolve on either adjacent edge; only later taps control the
    -- pins, making the selected tail bounded to one 4 ns uncertainty window.
    process(clock_4x)
    begin
        if rising_edge(clock_4x) then
            phi2_pipe(0) <= raw_phi2;
            phi2_pipe(1) <= phi2_pipe(0);
            phi2_pipe(2) <= phi2_pipe(1);
            phi2_pipe(3) <= phi2_pipe(2);
            phi2_pipe(4) <= phi2_pipe(3);
            phi2_pipe(5) <= phi2_pipe(4);
            phi2_pipe(6) <= phi2_pipe(5);
            phi2_pipe(7) <= phi2_pipe(6);
            phi2_pipe(8) <= phi2_pipe(7);
            phi2_pipe(9) <= phi2_pipe(8);
            phi2_pipe(10) <= phi2_pipe(9);
            phi2_pipe(11) <= phi2_pipe(10);

            d011_pending_meta <= d011_pending;
            d011_pending_sync <= d011_pending_meta;

            -- The request byte/address are captured during PHI2-low. Require
            -- the old request to disappear after each raw falling edge before
            -- another cycle can arm, so one long pending level cannot replay.
            if raw_phi2 = '0' then
                if phi2_pipe(0) = '1' then
                    d011_armed <= '0';
                    d011_rearm_ready <= '0';
                elsif d011_pending_sync = '0' then
                    d011_rearm_ready <= '1';
                elsif d011_rearm_ready = '1' then
                    d011_armed <= '1';
                end if;
            end if;

            -- Acquire address/R/W ownership first, then assert write direction
            -- and data at one of four raw-rise-relative 4 ns points. The top
            -- level still gates every early enable with raw PHI2, so falling-
            -- edge release and the accepted post-fall handoff are unchanged.
            if raw_phi2 = '0' then
                d011_addr_early_i <= '0';
                d011_write_early_i <= '0';
            else
                d011_addr_early_i <= d011_armed and phi2_pipe(1);
                case d011_start_select is
                when "00" =>
                    d011_write_early_i <= d011_armed and phi2_pipe(g_tap_d011_write);
                when "01" =>
                    d011_write_early_i <= d011_armed and phi2_pipe(g_tap_d011_write + 1);
                when "10" =>
                    d011_write_early_i <= d011_armed and phi2_pipe(g_tap_d011_write + 2);
                when others =>
                    d011_write_early_i <= d011_armed and phi2_pipe(g_tap_d011_write + 3);
                end case;
            end if;

            -- Register the selected outputs one tap early. This is cycle-
            -- equivalent to using the following tap combinationally, while
            -- removing the selector and shared high-fanout hold cone from
            -- the constrained paths to the slot pins.
            if delay_select(0) = '0' then
                rwn_low_hold_i <= write_latched and phi2_pipe(g_tap_rwn_hold);
            else
                rwn_low_hold_i <= write_latched and phi2_pipe(g_tap_rwn_hold + 1);
            end if;

            case delay_select is
            when "00" =>
                bus_hold_i <= write_latched and phi2_pipe(g_tap_bus_hold + 1);
            when "01" =>
                bus_hold_i <= write_latched and phi2_pipe(g_tap_bus_hold + 2);
            when "10" =>
                bus_hold_i <= write_latched and phi2_pipe(g_tap_bus_hold);
            when others =>
                bus_hold_i <= write_latched and phi2_pipe(g_tap_bus_hold + 1);
            end case;

            if reset = '1' then
                write_latched <= '0';
                rwn_low_hold_i <= '0';
                bus_hold_i <= '0';
                d011_pending_meta <= '0';
                d011_pending_sync <= '0';
                d011_armed <= '0';
                d011_rearm_ready <= '1';
                d011_addr_early_i <= '0';
                d011_write_early_i <= '0';
            elsif raw_phi2 = '1' and write_active = '1' then
                write_latched <= '1';
            elsif raw_phi2 = '0' and bus_tap = '0' then
                write_latched <= '0';
            end if;

            if reset = '1' then
                phi2_pipe <= (others => '0');
            end if;
        end if;
    end process;

    -- The 250 MHz sampler narrows the asynchronous-edge uncertainty to 4 ns.
    -- The four settings split the successful 125 MHz interval into early/late
    -- halves and test either a 4 ns or 8 ns address/data release guard.
    with delay_select select
        bus_tap <= phi2_pipe(g_tap_bus_hold + 2) when "00",
                   phi2_pipe(g_tap_bus_hold + 3) when "01",
                   phi2_pipe(g_tap_bus_hold + 1) when "10",
                   phi2_pipe(g_tap_bus_hold + 2) when others;

    rwn_low_hold <= enable and rwn_low_hold_i;
    bus_hold     <= enable and bus_hold_i;
    d011_addr_early <= enable and d011_addr_early_i;
    d011_write_early <= enable and d011_write_early_i;
end architecture;

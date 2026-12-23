library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- Grants the C128 a short /DMA release for DRAM refresh only when no DMA
-- transaction can overlap it. jiffy_critical is sampled solely at the start
-- of a window: an already-started release is never retracted mid-cycle.
entity dma_refresh_interlock is
generic (
    -- Maximum host periods since the last granted full release for which a
    -- D011 RMW may reserve the current period.
    g_rmw_max_age   : natural := 8 );
port (
    clock           : in  std_logic;
    reset           : in  std_logic;
    phi2_fall       : in  std_logic;
    dma_rel_win     : in  std_logic;
    dma_rel_off     : in  std_logic;
    request_pending : in  std_logic;
    host_stopped    : in  std_logic;
    dma_busy        : in  std_logic;
    phi2_recovered  : in  std_logic;
    dma_data_out    : in  std_logic;
    jiffy_critical  : in  std_logic;
    -- Qualified C64 slow-mode DEC/INC $D011 intent. This only vetoes the
    -- beginning of a release; an active release is never shortened.
    rmw_reserve     : in  std_logic := '0';
    -- One host period of advance notice for an imminent slow C64 external-I/O
    -- read. Unlike the multi-cycle RMW reservation, this pulse cannot hold off
    -- refresh across the rest of the instruction.
    io_read_reserve : in  std_logic := '0';

    release_grant   : out std_logic;
    refresh_period  : out std_logic;
    skip_count      : out std_logic_vector(3 downto 0) );
end entity;

architecture rtl of dma_refresh_interlock is
    signal win_q       : std_logic := '0';
    signal grant_i     : std_logic := '0';
    signal refresh_i   : std_logic := '0';
    signal skipped     : unsigned(3 downto 0) := (others => '0');
    signal rmw_age     : unsigned(7 downto 0) := (others => '0');
begin
    release_grant  <= grant_i;
    refresh_period <= refresh_i;
    skip_count     <= std_logic_vector(skipped);

    process(clock)
        variable otherwise_eligible : boolean;
        variable rmw_veto           : boolean;
        variable io_read_veto       : boolean;
    begin
        if rising_edge(clock) then
            if reset = '1' then
                win_q    <= '0';
                grant_i  <= '0';
                refresh_i <= '0';
                skipped  <= (others => '0');
                rmw_age  <= (others => '0');
            else
                win_q <= dma_rel_win;
                if dma_rel_win = '1' and win_q = '0' then
                    otherwise_eligible :=
                        dma_rel_off = '0' and request_pending = '0' and
                        host_stopped = '1' and dma_busy = '0' and
                        phi2_recovered = '0' and dma_data_out = '0';

                    rmw_veto := rmw_reserve = '1' and
                                to_integer(rmw_age) < g_rmw_max_age;
                    io_read_veto := io_read_reserve = '1';

                    if otherwise_eligible and jiffy_critical = '0' and
                       not rmw_veto and not io_read_veto
                    then
                        grant_i   <= '1';
                        refresh_i <= '1';
                        rmw_age   <= (others => '0');
                    else
                        grant_i <= '0';
                        if to_integer(rmw_age) < g_rmw_max_age then
                            rmw_age <= rmw_age + 1;
                        end if;
                        if otherwise_eligible and jiffy_critical = '1' and
                           skipped /= "1111"
                        then
                            skipped <= skipped + 1;
                        end if;
                    end if;
                elsif dma_rel_win = '0' then
                    grant_i <= '0';
                end if;

                if phi2_fall = '1' then
                    refresh_i <= '0';
                end if;
            end if;
        end if;
    end process;
end architecture;

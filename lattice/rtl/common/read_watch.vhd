-- Says when the data of a DDR2 read is there, by counting.
--
-- DQSBUFM has an output for this, DATAVALID, but the open tools have no timing
-- for it, and one missed pulse leaves its reader waiting for ever. The time from
-- command to data is fixed once the DDR2 is calibrated. So learn it from
-- DATAVALID, from 16 lone reads that agree, and from then on only compare.
--
-- diag: 12 learnt, 11 a missing pulse was seen half a clock early, 10 or half a
-- clock late, 9..8 pulses that were not due (stops at 3), 7..0 pulses missing.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity read_watch is
    port (
        clock     : in  std_logic;
        reset     : in  std_logic;
        sent      : in  std_logic;      -- a read was accepted in the last clock
        valid     : in  std_logic;      -- DATAVALID
        reply_due : out std_logic;      -- as valid, but dependable
        diag      : out std_logic_vector(12 downto 0) );
end entity;

architecture rtl of read_watch is
    constant c_longest : natural := 31;
    signal pipe     : std_logic_vector(c_longest downto 0) := (others => '0');
    signal latency, place, elapsed : unsigned(4 downto 0) := (others => '0');
    signal timing, alone, timed    : std_logic := '0';
    signal agreed   : unsigned(3 downto 0) := (others => '0');
    signal learnt   : std_logic := '0';
    signal due      : std_logic;
    signal due_q, valid_q, valid_f, valid_f_q : std_logic := '0';
    signal missed   : std_logic := '0';
    signal missing  : unsigned(7 downto 0) := (others => '0');
    signal extra    : unsigned(1 downto 0) := (others => '0');
    signal early, late : std_logic := '0';
begin
    due       <= pipe(to_integer(latency));
    reply_due <= due when learnt = '1' else valid;
    diag      <= learnt & early & late & std_logic_vector(extra) & std_logic_vector(missing);

    valid_f <= valid when falling_edge(clock);

    process(clock)
    begin
        if rising_edge(clock) then
            pipe      <= pipe(c_longest - 1 downto 0) & sent;
            due_q     <= due;
            valid_q   <= valid;
            valid_f_q <= valid_f;       -- half a clock before valid_q
            missed    <= '0';

            if learnt = '0' then
                -- Time a read that has no other within 32 clocks before it.
                elapsed <= elapsed + 1;
                if sent = '1' then
                    elapsed <= (others => '0');
                    timing  <= '1';
                    alone   <= not timing;
                elsif elapsed = 31 then
                    timing  <= '0';
                end if;
                if valid_q = '1' and timing = '1' and alone = '1' then
                    alone <= '0';
                    place <= elapsed - 1;       -- valid_q is a clock late
                    timed <= '1';
                end if;
                if timed = '1' then
                    timed <= '0';
                    if place = latency then
                        agreed <= agreed + 1;
                        if agreed = 15 then
                            learnt <= '1';
                        end if;
                    else
                        latency <= place;
                        agreed  <= (others => '0');
                    end if;
                end if;
            else
                if due_q = '1' and valid_q = '0' then
                    missed <= '1';
                    early  <= early or valid_f_q;
                    if missing /= 255 then
                        missing <= missing + 1;
                    end if;
                end if;
                if missed = '1' and valid_f_q = '1' then
                    late <= '1';
                end if;
                if due_q = '0' and valid_q = '1' and extra /= 3 then
                    extra <= extra + 1;
                end if;
            end if;

            if reset = '1' then
                pipe    <= (others => '0');
                learnt  <= '0';
                timing  <= '0';
                timed   <= '0';
                agreed  <= (others => '0');
                missing <= (others => '0');
                extra   <= (others => '0');
                early   <= '0';
                late    <= '0';
            end if;
        end if;
    end process;
end architecture;

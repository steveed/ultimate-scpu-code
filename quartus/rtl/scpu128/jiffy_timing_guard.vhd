library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- Recognize bounded, cycle-counted IEC byte routines in the SuperCPU ROM.
-- C128 per-byte traffic is bracketed by $D030. The $D072 bulk receiver uses
-- the same concrete DATA/CLK/four-sample handshake in C64 and C128 modes, so
-- that detector is mode-independent while the $D030 detector remains C128-only.
entity jiffy_timing_guard is
port (
    clock         : in  std_logic;
    reset         : in  std_logic;
    enable        : in  std_logic;
    c128_mode     : in  std_logic;
    -- CMD's sector-oriented JiffyLoad uses $D072 instead of the per-byte
    -- $D030 bracket. The core already decodes that ROM slow-mode request.
    bulk_enable   : in  std_logic;
    phi2_tick     : in  std_logic;

    io_done       : in  std_logic;
    io_read       : in  std_logic;
    io_address    : in  std_logic_vector(15 downto 0);
    io_write_data : in  std_logic_vector(7 downto 0);
    io_read_data  : in  std_logic_vector(7 downto 0);

    slow_force    : out std_logic;
    critical      : out std_logic;

    -- Passive diagnostics. These do not participate in the guard decision:
    -- status[7] is a sticky timed-byte timeout, status[6:4] is the largest
    -- completed timed-byte read count, status[3:1] is the live state and
    -- status[0] mirrors critical. fifth_data is the fifth timed $DD00 read
    -- (the cleanup BIT used for branching), and max_ticks is the longest
    -- successfully closed timed interval.
    debug_status  : out std_logic_vector(7 downto 0);
    debug_fifth   : out std_logic_vector(7 downto 0);
    debug_ticks   : out std_logic_vector(7 downto 0) );
end entity;

architecture rtl of jiffy_timing_guard is
    type t_state is (idle, precritical, polling, timed_byte, closing_tail);
    signal state : t_state := idle;

    -- The bulk loader at $01:0197 receives up to 254 bytes under one $D072
    -- scope. Do not hold refresh for the whole sector. Each byte announces
    -- itself with a $DD00 write whose DATA-output bit is set, tests CLK, then
    -- releases DATA and performs exactly four timed reads.
    type t_bulk_state is (bulk_idle, bulk_probe, bulk_armed, bulk_timed);
    signal bulk_state : t_bulk_state := bulk_idle;
    signal bulk_timeout : unsigned(7 downto 0) := (others => '0');
    signal bulk_read_count : unsigned(2 downto 0) := (others => '0');

    -- precritical covers the first transmit edge. Receive polling becomes
    -- noncritical after the first unsuccessful sample, then protects the
    -- timed byte as soon as the drive reports ready. The timed-byte timeout
    -- is a progress watchdog: each completed $DD00 access reloads it. That
    -- lets a legitimate byte take more than 128 host periods while still
    -- releasing an interrupted bracket 128 periods after its last activity.
    signal timeout : unsigned(11 downto 0) := (others => '0');
    signal read_count       : unsigned(2 downto 0) := (others => '0');
    signal max_read_count   : unsigned(2 downto 0) := (others => '0');
    signal timed_ticks      : unsigned(7 downto 0) := (others => '0');
    signal max_timed_ticks  : unsigned(7 downto 0) := (others => '0');
    signal timeout_seen     : std_logic := '0';
    signal fifth_data       : std_logic_vector(7 downto 0) := (others => '0');
    signal state_debug      : std_logic_vector(2 downto 0);
    signal byte_critical    : std_logic;
    signal bulk_critical    : std_logic;
    signal critical_i       : std_logic;
begin
    slow_force  <= '0' when state = idle else '1';
    byte_critical <= '1' when state = precritical or state = timed_byte or
                              state = closing_tail else '0';
    bulk_critical <= '0' when bulk_state = bulk_idle else '1';
    critical_i <= byte_critical or bulk_critical;
    critical    <= critical_i;
    state_debug <= "101" when bulk_state = bulk_probe else
                   "110" when bulk_state = bulk_armed else
                   "111" when bulk_state = bulk_timed else
                   "000" when state = idle else
                   "001" when state = precritical else
                   "010" when state = polling else
                   "011" when state = timed_byte else "100";
    debug_status <= timeout_seen & std_logic_vector(max_read_count) &
                    state_debug & critical_i;
    debug_fifth <= fifth_data;
    debug_ticks <= std_logic_vector(max_timed_ticks);
    process(clock)
    begin
        if rising_edge(clock) then
            if reset = '1' or enable = '0' then
                state   <= idle;
                timeout <= (others => '0');
                read_count      <= (others => '0');
                max_read_count  <= (others => '0');
                timed_ticks     <= (others => '0');
                max_timed_ticks <= (others => '0');
                timeout_seen    <= '0';
                fifth_data      <= (others => '0');
                bulk_state      <= bulk_idle;
                bulk_timeout    <= (others => '0');
                bulk_read_count <= (others => '0');
            else
                -- $D030 has C128-specific meaning. Do not let ordinary C64
                -- VIC/control traffic arm that detector, but keep the exact
                -- $D072 bulk handshake below available in both personalities.
                if c128_mode = '0' then
                    state       <= idle;
                    timeout     <= (others => '0');
                    read_count  <= (others => '0');
                    timed_ticks <= (others => '0');
                elsif phi2_tick = '1' then
                    case state is
                    when precritical | timed_byte =>
                        if timeout <= 1 then
                            if state = timed_byte then
                                timeout_seen <= '1';
                                if read_count > max_read_count then
                                    max_read_count <= read_count;
                                end if;
                            end if;
                            state <= idle;
                            timeout <= (others => '0');
                        else
                            timeout <= timeout - 1;
                        end if;
                        if state = timed_byte and timed_ticks /= X"FF" then
                            timed_ticks <= timed_ticks + 1;
                        end if;
                    when polling | closing_tail =>
                        if timeout <= 1 then
                            state <= idle;
                            timeout <= (others => '0');
                        else
                            timeout <= timeout - 1;
                        end if;
                    when others =>
                        null;
                    end case;
                end if;

                if bulk_enable = '0' then
                    bulk_state      <= bulk_idle;
                    bulk_timeout    <= (others => '0');
                    bulk_read_count <= (others => '0');
                elsif phi2_tick = '1' and bulk_state /= bulk_idle then
                    if bulk_timeout <= 1 then
                        if bulk_state = bulk_timed then
                            timeout_seen <= '1';
                        end if;
                        bulk_state      <= bulk_idle;
                        bulk_timeout    <= (others => '0');
                        bulk_read_count <= (others => '0');
                    else
                        bulk_timeout <= bulk_timeout - 1;
                    end if;
                end if;

                if io_done = '1' then
                    if c128_mode = '1' then
                    if io_read = '0' and io_address = X"D030" then
                        case state is
                        when idle =>
                            if io_write_data = X"00" then
                                state <= precritical;
                                -- Transmit rejects raster phases 6 and 7. On
                                -- NTSC the first edge can arrive after the old
                                -- 128-tick watchdog, so cover two full lines.
                                timeout <= to_unsigned(256, timeout'length);
                            end if;
                        when precritical | polling =>
                            -- A second $D030 write closes an aborted bracket.
                            state <= idle;
                            timeout <= (others => '0');
                        when timed_byte =>
                            -- Keep refresh blocked through the physical bus
                            -- driver's tail, which outlives rack/dack.
                            if read_count > max_read_count then
                                max_read_count <= read_count;
                            end if;
                            if timed_ticks > max_timed_ticks then
                                max_timed_ticks <= timed_ticks;
                            end if;
                            state <= closing_tail;
                            timeout <= to_unsigned(2, timeout'length);
                        when closing_tail =>
                            -- A new STZ can begin the next byte immediately.
                            if io_write_data = X"00" then
                                state <= precritical;
                                timeout <= to_unsigned(256, timeout'length);
                            end if;
                        end case;
                    elsif (state = precritical or state = polling) and
                          io_address = X"DD00"
                    then
                        -- precritical is already blocking refresh, so a
                        -- transmit write cannot lose its first visible edge.
                        -- An unsuccessful receive sample switches to polling,
                        -- where refresh is allowed until CLK/DATA is released.
                        if io_read = '0' or
                           io_read_data(7 downto 6) /= "00"
                        then
                            state <= timed_byte;
                            timeout <= to_unsigned(128, timeout'length);
                            read_count <= (others => '0');
                            timed_ticks <= (others => '0');
                        else
                            state <= polling;
                            timeout <= to_unsigned(4095, timeout'length);
                        end if;
                    elsif state = timed_byte and io_address = X"DD00"
                    then
                        timeout <= to_unsigned(128, timeout'length);
                        if io_read = '1' then
                            if read_count = 4 then
                                fifth_data <= io_read_data;
                            end if;
                            if read_count /= 7 then
                                read_count <= read_count + 1;
                            end if;
                        end if;
                    end if;
                    end if;

                    -- Sector JiffyLoad has no $D030 pair. Under the ROM's
                    -- $D072 slow-mode scope, recognize only its concrete bus
                    -- handshake: DATA active write, successful CLK test,
                    -- DATA release write, then four samples. C64 DOS 2.04
                    -- executes this exact sequence at $F7BE-$F7DE. Keeping it
                    -- mode-independent protects one byte without blocking
                    -- mirror bandwidth for the full sector.
                    if bulk_enable = '1' and io_address = X"DD00" then
                        case bulk_state is
                        when bulk_idle =>
                            if io_read = '0' and io_write_data(5) = '1' then
                                bulk_state      <= bulk_probe;
                                bulk_timeout    <= to_unsigned(128, bulk_timeout'length);
                                bulk_read_count <= (others => '0');
                            end if;
                        when bulk_probe =>
                            if io_read = '1' then
                                if io_read_data(6) = '1' then
                                    bulk_state   <= bulk_armed;
                                    bulk_timeout <= to_unsigned(128, bulk_timeout'length);
                                else
                                    bulk_state   <= bulk_idle;
                                    bulk_timeout <= (others => '0');
                                end if;
                            elsif io_write_data(5) = '1' then
                                bulk_timeout <= to_unsigned(128, bulk_timeout'length);
                            else
                                bulk_state   <= bulk_idle;
                                bulk_timeout <= (others => '0');
                            end if;
                        when bulk_armed =>
                            if io_read = '0' then
                                if io_write_data(5) = '0' then
                                    bulk_state      <= bulk_timed;
                                    bulk_timeout    <= to_unsigned(128, bulk_timeout'length);
                                    bulk_read_count <= (others => '0');
                                else
                                    bulk_state   <= bulk_probe;
                                    bulk_timeout <= to_unsigned(128, bulk_timeout'length);
                                end if;
                            end if;
                        when bulk_timed =>
                            if io_read = '1' then
                                if bulk_read_count = 3 then
                                    bulk_state      <= bulk_idle;
                                    bulk_timeout    <= (others => '0');
                                    bulk_read_count <= (others => '0');
                                    if max_read_count < 4 then
                                        max_read_count <= to_unsigned(4, max_read_count'length);
                                    end if;
                                else
                                    bulk_read_count <= bulk_read_count + 1;
                                    bulk_timeout <= to_unsigned(128, bulk_timeout'length);
                                end if;
                            elsif io_write_data(5) = '1' then
                                bulk_state      <= bulk_probe;
                                bulk_timeout    <= to_unsigned(128, bulk_timeout'length);
                                bulk_read_count <= (others => '0');
                            end if;
                        end case;
                    end if;
                end if;
            end if;
        end if;
    end process;
end architecture;

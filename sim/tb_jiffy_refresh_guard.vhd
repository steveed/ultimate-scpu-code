library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_jiffy_refresh_guard is
end entity;

architecture sim of tb_jiffy_refresh_guard is
    signal clock         : std_logic := '0';
    signal reset         : std_logic := '1';
    signal enable        : std_logic := '1';
    signal c128_mode     : std_logic := '1';
    signal bulk_enable   : std_logic := '0';
    signal phi2_tick     : std_logic := '0';
    signal io_done       : std_logic := '0';
    signal io_read       : std_logic := '1';
    signal io_address    : std_logic_vector(15 downto 0) := (others => '0');
    signal io_write_data : std_logic_vector(7 downto 0) := (others => '0');
    signal io_read_data  : std_logic_vector(7 downto 0) := (others => '0');
    signal slow_force    : std_logic;
    signal critical      : std_logic;
    signal debug_status  : std_logic_vector(7 downto 0);
    signal debug_fifth   : std_logic_vector(7 downto 0);
    signal debug_ticks   : std_logic_vector(7 downto 0);

    signal dma_rel_win     : std_logic := '0';
    signal dma_rel_off     : std_logic := '0';
    signal request_pending : std_logic := '0';
    signal host_stopped    : std_logic := '1';
    signal dma_busy        : std_logic := '0';
    signal phi2_recovered  : std_logic := '0';
    signal dma_data_out    : std_logic := '0';
    signal phi2_fall       : std_logic := '0';
    signal release_grant   : std_logic;
    signal refresh_period  : std_logic;
    signal skip_count      : std_logic_vector(3 downto 0);
begin
    clock <= not clock after 8 ns;

    i_guard: entity work.jiffy_timing_guard
        port map (
            clock => clock, reset => reset, enable => enable,
            c128_mode => c128_mode, bulk_enable => bulk_enable,
            phi2_tick => phi2_tick,
            io_done => io_done, io_read => io_read,
            io_address => io_address, io_write_data => io_write_data,
            io_read_data => io_read_data, slow_force => slow_force,
            critical => critical, debug_status => debug_status,
            debug_fifth => debug_fifth, debug_ticks => debug_ticks);

    i_interlock: entity work.dma_refresh_interlock
        port map (
            clock => clock, reset => reset, phi2_fall => phi2_fall,
            dma_rel_win => dma_rel_win, dma_rel_off => dma_rel_off,
            request_pending => request_pending, host_stopped => host_stopped,
            dma_busy => dma_busy, phi2_recovered => phi2_recovered,
            dma_data_out => dma_data_out, jiffy_critical => critical,
            release_grant => release_grant,
            refresh_period => refresh_period, skip_count => skip_count);

    process
        procedure step is
        begin
            wait until rising_edge(clock);
            wait for 1 ns;
        end procedure;

        procedure finish_io(
            constant rd   : std_logic;
            constant addr : std_logic_vector(15 downto 0);
            constant wd   : std_logic_vector(7 downto 0);
            constant rdv  : std_logic_vector(7 downto 0)) is
        begin
            io_read       <= rd;
            io_address    <= addr;
            io_write_data <= wd;
            io_read_data  <= rdv;
            io_done       <= '1';
            step;
            io_done       <= '0';
        end procedure;

        procedure host_tick is
        begin
            phi2_tick <= '1';
            step;
            phi2_tick <= '0';
        end procedure;

        procedure host_ticks(constant count : natural) is
        begin
            for i in 1 to count loop
                host_tick;
            end loop;
        end procedure;
    begin
        step;
        reset <= '0';
        step;

        -- Opening $D030 protects the first timed access. The v1 detector
        -- waited for that access to finish, which was one edge too late.
        finish_io('0', X"D030", X"00", X"00");
        assert slow_force = '1' and critical = '1'
            report "$D030 did not protect the first timed access" severity failure;

        dma_rel_win <= '1';
        step;
        assert release_grant = '0' and refresh_period = '0' and skip_count = X"1"
            report "precritical state did not suppress refresh" severity failure;
        dma_rel_win <= '0';
        step;

        -- The transmit routine opens $D030 before rejecting raster phases 6
        -- and 7. An NTSC worst case crosses two scanlines, so a valid first
        -- edge can arrive more than 128 host ticks after the opening write.
        host_ticks(160);
        assert slow_force = '1' and critical = '1' and debug_status(7) = '0'
            report "precritical guard expired during a valid transmit raster wait"
            severity failure;

        -- An unsuccessful receive poll leaves the protected prelude and
        -- allows refresh while the routine waits for the drive.
        finish_io('1', X"DD00", X"00", X"00");
        assert critical = '0' and slow_force = '1'
            report "unsuccessful receive poll did not enter polling" severity failure;

        dma_rel_win <= '1';
        step;
        assert release_grant = '1' and refresh_period = '1'
            report "polling state incorrectly blocked refresh" severity failure;

        -- A successful receive poll may arrive after release began. It
        -- protects future periods but must not retract this release.
        finish_io('1', X"DD00", X"00", X"40");
        assert critical = '1' and release_grant = '1'
            report "critical start retracted an active refresh release" severity failure;

        dma_rel_win <= '0';
        step;
        assert release_grant = '0' severity failure;

        dma_rel_win <= '1';
        step;
        assert release_grant = '0' and skip_count = X"2"
            report "timed byte did not suppress the next refresh window" severity failure;
        dma_rel_win <= '0';
        step;

        -- A legitimate timed byte may span more than 128 host periods. Each
        -- completed $DD00 access must reload the progress watchdog instead
        -- of allowing the whole-byte guard to expire.
        for gap in 1 to 3 loop
            for i in 1 to 100 loop
                host_tick;
            end loop;
            finish_io('1', X"DD00", X"00", std_logic_vector(to_unsigned(gap, 8)));
            assert critical = '1'
                report "active timed byte expired despite $DD00 progress" severity failure;
        end loop;

        -- One more data read plus the cleanup BIT make five protected reads.
        finish_io('1', X"DD00", X"00", X"04");
        finish_io('1', X"DD00", X"00", X"A5");

        -- The close is data-independent: Normal mode restores zero too.
        finish_io('0', X"D030", X"00", X"00");
        assert debug_status(6 downto 4) = "101" and debug_fifth = X"A5"
            report "timed receive diagnostics did not capture five reads" severity failure;
        assert debug_status(7) = '0'
            report "progressing timed byte falsely reported a timeout" severity failure;
        assert critical = '1'
            report "$D030 close dropped protection before the drive tail" severity failure;
        host_tick;
        assert critical = '1' severity failure;
        host_tick;
        assert critical = '0' and slow_force = '0'
            report "post-cycle tail did not expire" severity failure;

        -- A fresh bracket returns to precritical, then a low poll re-enters
        -- the noncritical polling state.
        finish_io('0', X"D030", X"00", X"00");
        assert critical = '1' severity failure;
        finish_io('1', X"DD00", X"00", X"00");
        assert slow_force = '1' and critical = '0'
            report "unsuccessful receive poll blocked refresh" severity failure;

        -- A transmit write starts the interval, and timeout is bounded.
        finish_io('0', X"DD00", X"30", X"00");
        assert critical = '1'
            report "transmit write did not start timed interval" severity failure;
        for i in 1 to 128 loop
            host_tick;
        end loop;
        assert critical = '0' and slow_force = '0'
            report "timed interval timeout is not bounded to 128 host ticks" severity failure;

        -- CMD's sector JiffyLoad uses one $D072 scope for many bytes rather
        -- than opening $D030 around each one. The initial setup write has DATA
        -- clear and must not arm the guard.
        bulk_enable <= '1';
        finish_io('0', X"DD00", X"07", X"00");
        assert critical = '0' and slow_force = '0'
            report "bulk setup write falsely armed the byte guard" severity failure;

        -- DATA-active write starts a probe. CLK still active means no byte is
        -- coming, so the guard must release immediately rather than starving
        -- refresh while the drive waits between sectors.
        finish_io('0', X"DD00", X"27", X"00");
        assert critical = '1' and slow_force = '0'
            report "bulk byte handshake did not arm the guard" severity failure;
        finish_io('1', X"DD00", X"00", X"00");
        assert critical = '0'
            report "unsuccessful bulk CLK probe kept refresh blocked" severity failure;

        -- Successful probe, DATA release, then exactly four data samples.
        finish_io('0', X"DD00", X"27", X"00");
        finish_io('1', X"DD00", X"00", X"40");
        assert critical = '1' and debug_status(3 downto 1) = "110"
            report "successful bulk CLK probe did not await DATA release" severity failure;
        finish_io('0', X"DD00", X"07", X"00");
        assert critical = '1' and debug_status(3 downto 1) = "111"
            report "bulk DATA release did not start the four-sample interval" severity failure;

        dma_rel_win <= '1';
        step;
        assert release_grant = '0'
            report "bulk timed byte did not suppress refresh" severity failure;
        dma_rel_win <= '0';
        step;

        for i in 1 to 3 loop
            finish_io('1', X"DD00", X"00", std_logic_vector(to_unsigned(i, 8)));
            assert critical = '1'
                report "bulk guard ended before the fourth sample" severity failure;
        end loop;
        finish_io('1', X"DD00", X"00", X"04");
        assert critical = '0' and slow_force = '0'
            report "bulk guard did not release after the fourth sample" severity failure;

        dma_rel_win <= '1';
        step;
        assert release_grant = '1' and refresh_period = '1'
            report "bulk guard did not restore refresh between bytes" severity failure;
        dma_rel_win <= '0';
        step;
        bulk_enable <= '0';
        step;

        -- The $D030 detector remains C128-only.
        c128_mode <= '0';
        finish_io('0', X"D030", X"00", X"00");
        assert critical = '0' and slow_force = '0'
            report "C64 mode armed the C128 Jiffy guard" severity failure;

        -- C64 DOS 2.04's fast receiver at $F7BE-$F7DE runs under one $D072
        -- scope and uses the same bounded handshake: DATA active, CLK ready,
        -- DATA release, then four samples. It must receive the bulk protection
        -- even though the C128-only $D030 detector above is disabled.
        bulk_enable <= '1';
        finish_io('0', X"DD00", X"27", X"00");
        assert critical = '1' and slow_force = '0'
            report "C64 bulk handshake did not arm the guard" severity failure;
        finish_io('1', X"DD00", X"00", X"40");
        finish_io('0', X"DD00", X"07", X"00");
        for i in 1 to 3 loop
            finish_io('1', X"DD00", X"00", std_logic_vector(to_unsigned(i, 8)));
            assert critical = '1'
                report "C64 bulk guard ended before the fourth sample"
                severity failure;
        end loop;
        finish_io('1', X"DD00", X"00", X"04");
        assert critical = '0' and slow_force = '0'
            report "C64 bulk guard did not release after the fourth sample"
            severity failure;

        -- Unrelated C64 CIA2 traffic must not arm a broad detector. It caused
        -- false timeouts while the machine was idle and changed the read tap
        -- before a sector transfer had even begun.
        finish_io('1', X"DD00", X"00", X"40");
        finish_io('0', X"DD00", X"07", X"00");
        assert critical = '0'
            report "ordinary C64 CIA2 traffic armed the sector guard"
            severity failure;
        bulk_enable <= '0';
        step;

        report "tb_jiffy_refresh_guard PASS" severity note;
        wait;
    end process;
end architecture;

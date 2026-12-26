library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.slot_bus_pkg.all;
use work.mem_bus_pkg.all;
use work.dma_bus_pkg.all;

entity scpu128_bridge is
generic (
    g_clock_hz      : natural := 62_500_000;
    g_register_access : boolean := false;
    g_rom_base      : std_logic_vector(27 downto 0) := X"0F00000";
    g_mem_tag       : std_logic_vector(7 downto 0) := X"5C" );
port (
    clock           : in  std_logic;
    reset           : in  std_logic;

    enable          : in  std_logic;
    soft_reset      : in  std_logic;
    host_stop       : in  std_logic;

    c128_reset      : in  std_logic;
    c128_stopped    : in  std_logic;

    phi2_tick       : in  std_logic;
    phi2_fall       : in  std_logic := '0';
    trust_rom       : in  std_logic := '0';
    jiffy_slow      : in  std_logic := '0';
    jiffy_critical  : in  std_logic := '0';
    phi2            : in  std_logic;
    ba              : in  std_logic;
    irq_n           : in  std_logic;
    nmi_n           : in  std_logic;
    irq_mask        : in  std_logic := '0';
    mirror_off      : in  std_logic := '0';
    mmu_stall       : in  std_logic_vector(7 downto 0) := (others => '0');
    host_c64        : in  std_logic := '0';
    col80           : in  std_logic := '1';
    -- Echo SuperCPU-register writes onto the bus. See cart_slot_pkg.
    reg_echo        : in  std_logic := '0';

    slot_req        : in  t_slot_req;
    slot_resp       : out t_slot_resp := c_slot_resp_init;

    mem_req         : out t_mem_req_32 := c_mem_req_32_init;
    mem_resp        : in  t_mem_resp_32;

    -- Master port onto the real C64/C128 bus (see scpu128_core).
    dma_req         : out t_dma_req := c_dma_req_init;
    dma_resp        : in  t_dma_resp := c_dma_resp_init;

    debug_select    : in  std_logic_vector(7 downto 0);
    debug_data      : out std_logic_vector(7 downto 0);
    c64_mode_out    : out std_logic;
    turbo           : in  std_logic := '1';
    jiffy           : in  std_logic := '1';
    iec_active_out  : out std_logic;
    rom_slow_active : out std_logic;
    slow_mode_out   : out std_logic;

    request_stop    : out std_logic;
    active          : out std_logic;
    host_owned      : out std_logic;
    c64_slow_d011_rmw_intent : out std_logic := '0';
    c64_slow_io_read_intent : out std_logic := '0';
    c64_slow_cpu_step : out std_logic := '0';
    c64_slow_rdy_block : out std_logic := '0';
    c64_slow_ba_block  : out std_logic := '0';
    -- What SignalTap would show; for boards without it. May be left open.
    trace_out       : out std_logic_vector(127 downto 0);
    core_running    : out std_logic;
    core_heartbeat  : out std_logic;
    core_halted     : out std_logic;
    vdcq_data       : out std_logic_vector(31 downto 0);
    vdcq_we         : out std_logic );
end entity;

architecture rtl of scpu128_bridge is
    signal active_i       : std_logic := '0';
    signal host_owned_i   : std_logic := '0';
    signal core_addr      : std_logic_vector(23 downto 0);
    signal core_din       : std_logic_vector(7 downto 0);
    signal core_dout      : std_logic_vector(7 downto 0);
    signal core_flags     : std_logic_vector(7 downto 0);
    signal core_reset_vector_l : std_logic_vector(7 downto 0);
    signal core_reset_vector_h : std_logic_vector(7 downto 0);
    signal core_first0_l : std_logic_vector(7 downto 0);
    signal core_first0_h : std_logic_vector(7 downto 0);
    signal core_first0_data : std_logic_vector(7 downto 0);
    signal core_first1_l : std_logic_vector(7 downto 0);
    signal core_first1_h : std_logic_vector(7 downto 0);
    signal core_first1_data : std_logic_vector(7 downto 0);
    signal core_read_count : std_logic_vector(7 downto 0);
    signal core_extra : std_logic_vector(7 downto 0);
    signal core_fetch_snapshot : std_logic_vector(127 downto 0);
    signal core_dirty_lo    : std_logic_vector(7 downto 0) := X"00";
    signal core_dirty_hi    : std_logic_vector(7 downto 0) := X"00";
    signal core_dirty_busy  : std_logic := '0';
    signal core_dirty_done  : std_logic := '0';
    signal core_vdc_reg     : std_logic_vector(7 downto 0) := X"00";
    signal core_perf_data   : std_logic_vector(7 downto 0) := X"00";
    signal dirty_latch      : std_logic := '0';
    signal perf_latch       : std_logic := '0';
    signal perf_select      : unsigned(5 downto 0) := (others => '0');
    signal fetch_flush      : std_logic := '0';
    signal debug_select_d   : std_logic_vector(7 downto 0) := X"00";
    signal debug_pc_l_snap  : std_logic_vector(7 downto 0) := X"00";
    signal debug_pc_h_snap  : std_logic_vector(7 downto 0) := X"00";
    signal debug_flag_snap  : std_logic_vector(7 downto 0) := X"00";
begin
    slot_resp <= c_slot_resp_init;

    request_stop <= enable and host_stop;
    active       <= active_i;
    host_owned   <= host_owned_i;
    -- $A1-$C8 form one contiguous 40-byte, little-endian snapshot window.
    -- Subtraction deliberately wraps across the low-six-bit boundary.
    perf_select <= unsigned(debug_select(5 downto 0)) - to_unsigned(16#21#, 6);

    i_core: entity work.scpu128_core
    generic map (
        g_clock_hz => g_clock_hz,
        g_register_access => g_register_access,
        g_rom_base => g_rom_base,
        g_mem_tag  => g_mem_tag )
    port map (
        clock      => clock,
        reset      => reset,

        enable     => active_i,
        soft_reset => soft_reset,
        host_owned => host_owned_i,
        -- Real slot interrupts, already synchronised upstream as irqn_c/nmin_c.
        -- The C128 editor scans the keyboard and blinks the cursor from the
        -- IRQ handler, so masking these leaves the machine sitting in the
        -- editor's key-wait loop forever with a static cursor.
        mirror_off => mirror_off,
        mmu_stall  => mmu_stall,
        host_c64   => host_c64,
        col80      => col80,
        reg_echo   => reg_echo,
        irq_n      => irq_n or irq_mask,
        nmi_n      => nmi_n,

        mem_req    => mem_req,
        mem_resp   => mem_resp,

        dma_req    => dma_req,
        dma_resp   => dma_resp,
        c128_stopped => c128_stopped,
        phi2_tick    => phi2_tick,
        phi2_fall    => phi2_fall,
        ba           => ba,
        trust_rom    => trust_rom,
        jiffy_slow   => jiffy_slow,
        jiffy_critical => jiffy_critical,

        running    => core_running,
        heartbeat  => core_heartbeat,
        halted     => core_halted,
        c64_slow_d011_rmw_intent => c64_slow_d011_rmw_intent,
        c64_slow_io_read_intent => c64_slow_io_read_intent,
        c64_slow_cpu_step => c64_slow_cpu_step,
        c64_slow_rdy_block => c64_slow_rdy_block,
        c64_slow_ba_block => c64_slow_ba_block,
        debug_addr => core_addr,
        debug_sp   => open,
        trace_out     => trace_out,
        debug_opfetch => open,
        debug_din  => core_din,
        debug_dout => core_dout,
        debug_flags=> core_flags,
        debug_reset_vector_l => core_reset_vector_l,
        debug_reset_vector_h => core_reset_vector_h,
        debug_first0_l => core_first0_l,
        debug_first0_h => core_first0_h,
        debug_first0_data => core_first0_data,
        debug_first1_l => core_first1_l,
        debug_first1_h => core_first1_h,
        debug_first1_data => core_first1_data,
        debug_read_count => core_read_count,
        debug_extra => core_extra,
        debug_fetch_snapshot => core_fetch_snapshot,

        c64_mode_out => c64_mode_out,
        turbo        => turbo,
        jiffy        => jiffy,
        iec_active_out => iec_active_out,
        rom_slow_active => rom_slow_active,

        dirty_latch => dirty_latch,
        dirty_group => unsigned(debug_select(3 downto 0)),
        dirty_lo    => core_dirty_lo,
        dirty_hi    => core_dirty_hi,
        dirty_busy  => core_dirty_busy,
        dirty_done  => core_dirty_done,
        perf_latch        => perf_latch,
        perf_debug_select => perf_select,
        perf_debug_data   => core_perf_data,
        fetch_flush       => fetch_flush,
        vdc_debug_select => unsigned(debug_select(5 downto 0)),
        vdc_debug_data   => core_vdc_reg,
        vdcq_data        => vdcq_data,
        vdcq_we          => vdcq_we );

    -- Core debug byte 0 already carries effective slow mode in bit 6. Reuse
    -- that timing-proven observation path instead of adding fanout inside the
    -- CPU hierarchy solely for the front-panel indicator.
    slow_mode_out <= core_first0_data(6);

    -- LATCH THE DIRTY BITMAP WHEN FIRMWARE SELECTS IT.
    --
    -- $80-$8F select one of sixteen 4K VDC groups and start its block-RAM
    -- scan. Firmware polls $90, then reads the snapshot at $91/$92.
    p_dirty_latch: process(clock)
    begin
        if rising_edge(clock) then
            debug_select_d <= debug_select;
            if debug_select(7 downto 4) = X"8" and
               debug_select_d /= debug_select
            then
                dirty_latch <= '1';
            else
                dirty_latch <= '0';
            end if;

            if debug_select = X"A0" and debug_select_d /= X"A0" then
                perf_latch <= '1';
            else
                perf_latch <= '0';
            end if;

            -- $E0 is outside the performance and VDC windows. Firmware uses
            -- an edge here after modifying executable shadow DDR directly.
            -- MOVED $D0 -> $E0. Perf slot 11 needs $CD..$D0, and nothing in
            -- firmware writes this selector today, so the move is free now and
            -- would not have been later.
            if debug_select = X"E0" and debug_select_d /= X"E0" then
                fetch_flush <= '1';
            else
                fetch_flush <= '0';
            end if;

            -- $D1 takes one coherent CPU snapshot.  $D1/$D2 return the PC
            -- and $D3 returns P.I, microstate and the instruction low nibble.
            if debug_select = X"D1" and debug_select_d /= X"D1" then
                debug_pc_l_snap <= core_reset_vector_l;
                debug_pc_h_snap <= core_reset_vector_h;
                debug_flag_snap <= core_flags;
            end if;
        end if;
    end process;

    process(debug_select, core_addr, core_din, core_dout, core_flags,
            core_reset_vector_l, core_reset_vector_h,
            core_first0_l, core_first0_h, core_first0_data,
            core_first1_l, core_first1_h, core_first1_data,
            core_dirty_lo, core_dirty_hi, core_dirty_busy,
            core_dirty_done,
            core_read_count, core_extra, core_fetch_snapshot,
            core_vdc_reg, core_perf_data,
            debug_pc_l_snap, debug_pc_h_snap, debug_flag_snap)
    begin
        if debug_select(7 downto 6) = "01" then
            debug_data <= core_vdc_reg;
        elsif debug_select = X"90" then
            -- Bit 0 is sticky DONE; bit 1 remains live BUSY for diagnostics.
            debug_data <= "000000" & core_dirty_busy & core_dirty_done;
        elsif debug_select = X"91" then
            debug_data <= core_dirty_lo;
        elsif debug_select = X"92" then
            debug_data <= core_dirty_hi;
        elsif debug_select = X"D1" then
            debug_data <= debug_pc_l_snap;
        elsif debug_select = X"D2" then
            debug_data <= debug_pc_h_snap;
        elsif debug_select = X"D3" then
            debug_data <= debug_flag_snap;
        elsif debug_select = X"D4" then
            debug_data <= core_first1_h;
        elsif debug_select = X"D5" then
            debug_data <= core_first1_data;
        elsif debug_select = X"D6" then
            debug_data <= core_first1_l;
        elsif debug_select = X"F6" then
            debug_data <= core_fetch_snapshot(7 downto 0);
        elsif debug_select = X"F7" then
            debug_data <= core_fetch_snapshot(15 downto 8);
        elsif debug_select = X"F8" then
            debug_data <= core_fetch_snapshot(23 downto 16);
        elsif debug_select = X"F9" then
            debug_data <= core_fetch_snapshot(31 downto 24);
        elsif debug_select = X"FA" then
            debug_data <= core_fetch_snapshot(39 downto 32);
        elsif debug_select = X"FB" then
            debug_data <= core_fetch_snapshot(47 downto 40);
        elsif debug_select = X"FC" then
            debug_data <= core_fetch_snapshot(55 downto 48);
        elsif debug_select = X"FD" then
            debug_data <= core_fetch_snapshot(63 downto 56);
        elsif debug_select = X"E8" then
            debug_data <= core_fetch_snapshot(71 downto 64);
        elsif debug_select = X"E9" then
            debug_data <= core_fetch_snapshot(79 downto 72);
        elsif debug_select = X"EA" then
            debug_data <= core_fetch_snapshot(87 downto 80);
        elsif debug_select = X"EB" then
            debug_data <= core_fetch_snapshot(95 downto 88);
        elsif debug_select = X"EC" then
            debug_data <= core_fetch_snapshot(103 downto 96);
        elsif debug_select = X"ED" then
            debug_data <= core_fetch_snapshot(111 downto 104);
        elsif debug_select = X"EE" then
            debug_data <= core_fetch_snapshot(119 downto 112);
        elsif debug_select = X"EF" then
            debug_data <= core_fetch_snapshot(127 downto 120);
        -- $A1..$CC: ten original counters plus c_perf_iodma at slot 10
        -- ($C9..$CC). Do NOT extend past $CC - $D0 is the fetch_flush edge.
        elsif (debug_select >= X"A1" and debug_select <= X"CC") then
            debug_data <= core_perf_data;
        else
        case debug_select(3 downto 0) is
        when X"0" =>
            debug_data <= core_addr(7 downto 0);
        when X"1" =>
            debug_data <= core_addr(15 downto 8);
        when X"2" =>
            debug_data <= core_addr(23 downto 16);
        when X"3" =>
            -- Repurposed by the SCPU core: physical /IRQ falling-edge count.
            debug_data <= core_din;
        when X"4" =>
            -- Unqualified vector count in bits 7-1; live /IRQ in bit 0.
            debug_data <= core_dout;
        when X"5" =>
            debug_data <= core_flags;
        when X"6" =>
            debug_data <= core_reset_vector_l;
        when X"7" =>
            debug_data <= core_reset_vector_h;
        when X"8" =>
            debug_data <= core_first0_l;
        when X"9" =>
            debug_data <= core_first0_h;
        when X"A" =>
            debug_data <= core_first0_data;
        when X"B" =>
            debug_data <= core_first1_l;
        -- Repurposed from last_ctrl_pc, which nothing ever acted on, to the
        -- VDC dirty-page bitmap. See the core: this replaces a 4096-byte
        -- firmware scan that measured 700 ms per second on hardware.
        when X"C" =>
            debug_data <= core_dirty_lo;
        when X"D" =>
            debug_data <= core_dirty_hi;
        when X"E" =>
            -- IRQ-qualified 65816 VPB falling-edge count.
            debug_data <= core_read_count;
        when X"F" =>
            debug_data <= core_extra;
        when others =>
            debug_data <= X"00";
        end case;
        end if;
    end process;

    process(clock)
    begin
        if rising_edge(clock) then
            if enable = '1' and soft_reset = '0' and c128_reset = '0' then
                active_i <= '1';
            else
                active_i <= '0';
            end if;

            host_owned_i <= active_i and c128_stopped;

            if reset = '1' then
                active_i     <= '0';
                host_owned_i <= '0';
            end if;
        end if;
    end process;
end architecture;

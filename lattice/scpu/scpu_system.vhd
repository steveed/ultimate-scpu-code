-- The SuperCPU for the Ultimate II+L, without anything board specific: the
-- counterpart of quartus/rtl/top/ultimate_scpu128_top.vhd, which explains the
-- reasons behind most of this. Differences:
--   * 50/100/200 MHz instead of 62.5/125/250, so the clock-counted delays are
--     set to the nearest equal time. The read taps still need tuning.
--   * a RISC-V (fw_cpu) replaces the Nios.
--   * pins are split into value and enable, and the final PHI2 stage, a set of
--     hand-placed Cyclone LUTs there, is written out as logic.
--   * nothing is driven until the firmware opens the gate AND the Mac has sent
--     the arm command over JTAG.
--   * the VSP interrupt observer, a diagnostic, is left out.
-- phi2_n is low while the CPU owns the bus. *_t release their pins when high.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.dma_bus_pkg.all;
use work.io_bus_pkg.all;
use work.mem_bus_pkg.all;
use work.slot_bus_pkg.all;

entity scpu_system is
    generic (
        g_clock_hz     : natural := 50_000_000;
        g_reset_clocks : positive := 5_000_000 );   -- how long host_reset lasts
    port (
        clock, clock_2x, clock_4x : in std_logic;   -- 50, 100, 200 MHz, in phase
        reset          : in  std_logic;

        phi2_n, ba, rstn, rwn_i, irqn, nmin : in std_logic;
        addr_i         : in  std_logic_vector(15 downto 0);
        data_i         : in  std_logic_vector(7 downto 0);
        addr_o         : out std_logic_vector(15 downto 0);
        addr_t         : out std_logic_vector(15 downto 0);
        data_o         : out std_logic_vector(7 downto 0);
        data_t         : out std_logic_vector(7 downto 0);
        rwn_o, rwn_t   : out std_logic;
        dman_o, dman_oe : out std_logic;
        nmin_o, nmin_oe : out std_logic;
        game_t         : out std_logic;             -- low: pull the line low
        exrom_low      : out std_logic;
        buffer_en      : out std_logic;
        host_reset     : out std_logic;             -- high: reset the C128

        mem_req        : out t_mem_req_32;
        mem_resp       : in  t_mem_resp_32;
        ddr_io_req     : out t_io_req;
        ddr_io_resp    : in  t_io_resp;
        ddr_idle       : in  std_logic;
        ddr_unanswered : in  std_logic_vector(3 downto 0) := "0000";  -- for diagnosis
        ddr_lock_losses : in std_logic_vector(7 downto 0) := X"00";
        ddr_read_diag  : in  std_logic_vector(12 downto 0) := (others => '0');  -- see read_watch

        button         : in  std_logic_vector(2 downto 0);
        led            : out std_logic;
        slow           : out std_logic );
end entity;

architecture rtl of scpu_system is
    signal phi2_f, phi2_c : std_logic := '0';
    signal ba_f, ba_c : std_logic := '0';
    signal rwn_f, rwn_c : std_logic := '1';
    signal rstn_f, rstn_c : std_logic := '0';
    signal irqn_f, irqn_c : std_logic := '1';
    signal nmin_f, nmin_c : std_logic := '1';
    signal shadow_nmi_n : std_logic := '1';
    signal data_f, data_c : std_logic_vector(7 downto 0) := (others => '1');
    signal enable_scpu : std_logic := '0';
    signal soft_reset : std_logic := '0';
    signal host_stop_ctrl : std_logic := '0';
    signal host_nmi_ctrl : std_logic := '0';
    signal host_nmi_pin_n : std_logic;
    signal wr_tail_ctrl : std_logic_vector(4 downto 0);
    signal exrom_assert_i : std_logic;
    signal game_hold_i : std_logic;
    signal game_hold_q : std_logic := '0';
    signal dma_rel_off : std_logic := '0';
    signal rel_off_eff : std_logic;
    signal refresh_grant : std_logic := '0';
    signal refresh_period : std_logic := '0';
    signal c64_slow_d011_rmw_intent : std_logic := '0';
    signal c64_slow_io_read_intent : std_logic := '0';
    signal c64_slow_d011_rmw_reserve : std_logic := '0';
    signal c64_slow_io_read_reserve : std_logic := '0';
    signal reservation_test_mode : std_logic_vector(1 downto 0) := "00";
    signal jiffy_io_done : std_logic := '0';
    signal jiffy_slow : std_logic := '0';
    signal jiffy_critical : std_logic := '0';
    signal jiffy_bulk_enable : std_logic := '0';
    signal core_slow_mode : std_logic := '0';
    signal speed_led_pipe : std_logic_vector(1 downto 0) := (others => '0');
    signal jiffy_debug_status : std_logic_vector(7 downto 0) := (others => '0');
    signal jiffy_debug_fifth : std_logic_vector(7 downto 0) := (others => '0');
    signal jiffy_debug_ticks : std_logic_vector(7 downto 0) := (others => '0');
    signal vdcq_data : std_logic_vector(31 downto 0);
    signal vdcq_we : std_logic;
    signal turbo_ctrl : std_logic := '1';
    signal jiffy_ctrl : std_logic := '1';
    signal col80_ctrl : std_logic := '1';
    signal mirror_off_ctrl : std_logic := '0';
    signal mmu_stall_ctrl : std_logic_vector(7 downto 0) := (others => '0');
    signal host_c64_ctrl : std_logic := '0';
    signal irq_mask_ctrl : std_logic := '0';
    signal host_stopped : std_logic;
    signal turbo_fw : std_logic;
    signal jiffy_fw : std_logic;
    signal turbo_tog : std_logic := '0';
    signal jiffy_tog : std_logic := '0';
    signal btn_sync0 : std_logic_vector(2 downto 0) := (others => '1');
    signal btn_sync1 : std_logic_vector(2 downto 0) := (others => '1');
    signal btn_stable : std_logic_vector(2 downto 0) := (others => '1');
    signal btn_prev : std_logic_vector(2 downto 0) := (others => '1');
    signal btn_timer : unsigned(19 downto 0) := (others => '0');
    signal phi2_tick : std_logic;
    signal phi2_fall : std_logic;
    signal phi2_recovered : std_logic;
    signal dma_data_out : std_logic;
    signal vic_cycle : std_logic;
    signal prepare_dma : std_logic;
    signal sample_addr : std_logic;
    signal io_event : std_logic;
    signal bridge_dma_req : t_dma_req := c_dma_req_init;
    signal bridge_dma_resp : t_dma_resp := c_dma_resp_init;
    signal fw_dma_req : t_dma_req := c_dma_req_init;
    signal fw_dma_resp : t_dma_resp := c_dma_resp_init;
    signal master_dma_req : t_dma_req := c_dma_req_init;
    signal master_dma_resp : t_dma_resp := c_dma_resp_init;
    signal dma_owner : std_logic_vector(1 downto 0) := "00";
    signal dma_read_pending : std_logic := '0';
    signal dma_raw_n : std_logic;
    signal dma_pin_n : std_logic;
    signal dma_busy : std_logic;
    signal dma_rel_win : std_logic;
    signal dma_io_active : std_logic;
    signal address_out : std_logic_vector(15 downto 0);
    signal address_tri_h : std_logic;
    signal address_tri_l : std_logic;
    signal data_out : std_logic_vector(7 downto 0);
    signal data_tri : std_logic;
    signal rwn_out : std_logic;
    signal rwn_tri : std_logic;
    signal c64_rwn_owned : std_logic;
    signal c64_write_active : std_logic;
    signal c64_write_active_q : std_logic := '0';
    signal c64_rwn_low_hold : std_logic;
    signal c64_bus_hold : std_logic;
    signal c64_d011_write_pending : std_logic := '0';
    signal c64_d011_start_select : std_logic_vector(1 downto 0) := "01";
    signal c64_d011_addr_early : std_logic := '0';
    signal c64_d011_write_early : std_logic := '0';
    signal c64_addr_tri_h_eff : std_logic;
    signal c64_addr_tri_l_eff : std_logic;
    signal c64_data_tri_eff : std_logic;
    signal c64_rwn_tri_eff : std_logic;
    signal c64_rwn_out_eff : std_logic;
    signal game_static_req : std_logic;
    signal game_raw_req : std_logic;
    signal addr_f : std_logic_vector(15 downto 0) := (others => '0');
    signal addr_c : std_logic_vector(15 downto 0) := (others => '0');
    signal arm_addr_eq : std_logic;
    signal arm_addr_hit : std_logic := '0';
    signal arm_game_q : std_logic := '0';
    signal port_write_qual : std_logic := '0';
    signal port_wr_eq : std_logic;
    signal port_wr_hit : std_logic := '0';
    signal port_wr_tail : unsigned(1 downto 0) := "00";
    signal arm_tail : unsigned(1 downto 0) := (others => '0');
    signal slot_req : t_slot_req := c_slot_req_init;
    signal slot_resp : t_slot_resp;
    signal mem_reqs : t_mem_req_32_array(0 to 1);
    signal mem_resps : t_mem_resp_32_array(0 to 1);
    signal fw_mem_req : t_mem_req_32 := c_mem_req_32_init;
    signal fw_mem_resp : t_mem_resp_32 := c_mem_resp_32_init;
    signal core_mem_req : t_mem_req_32 := c_mem_req_32_init;
    signal core_mem_resp : t_mem_resp_32 := c_mem_resp_32_init;
    signal fw_ddr_io_req : t_io_req := c_io_req_init;
    signal fw_ddr_io_resp : t_io_resp := c_io_resp_stub;
    signal ddr_cal_done : std_logic;
    signal debug_select : std_logic_vector(7 downto 0) := X"00";
    signal debug_data : std_logic_vector(7 downto 0);
    signal core_debug_data : std_logic_vector(7 downto 0);
    signal dbg_hostwr : unsigned(7 downto 0) := (others => '0');
    signal dbg_match : unsigned(7 downto 0) := (others => '0');
    signal dbg_pulse : unsigned(7 downto 0) := (others => '0');
    signal host_wr_i : std_logic := '0';
    signal host_wr_d : std_logic := '0';
    signal match_d : std_logic := '0';
    signal pulse_d : std_logic := '0';
    signal c64_mode : std_logic;
    signal request_stop : std_logic;
    signal active : std_logic;
    signal host_owned : std_logic;
    signal core_running : std_logic;
    signal core_hb : std_logic;
    signal core_halted : std_logic;
    signal fw_waitrequest : std_logic;
    signal fw_readdata : std_logic_vector(31 downto 0);
    signal fw_readdatavalid : std_logic;
    signal fw_writedata : std_logic_vector(31 downto 0);
    signal fw_address : std_logic_vector(25 downto 0);
    signal fw_write : std_logic;
    signal fw_read : std_logic;
    signal fw_byteenable : std_logic_vector(3 downto 0);
    signal phi2            : std_logic;
    signal bus_low, addr_h_oe, addr_l_oe, data_hi_oe, rwn_hi_oe, rwn_low : std_logic;
    signal game_low, game_high : std_logic;
    signal logic_reset     : std_logic := '1';
    signal debug_data_q    : std_logic_vector(7 downto 0) := X"00";
    signal fw_gate, armed, gate_open, fw_led : std_logic;
    signal core_once_req   : t_mem_req_32;
    signal ddr_io_busy     : std_logic := '0';
    signal dma_pin_q, nmi_pin_q : std_logic := '1';
    signal status          : std_logic_vector(223 downto 0);
    signal reset_hold, reset_seen : std_logic := '0';
    signal reset_in        : std_logic;
    signal hold_time       : unsigned(23 downto 0) := (others => '0');
    signal fw_pc           : std_logic_vector(15 downto 0);
    signal core_trace      : std_logic_vector(127 downto 0);
begin
    process(clock)
    begin
        if rising_edge(clock) then
            logic_reset  <= reset or not rstn_c or reset_hold;
            debug_data_q <= debug_data;     -- see bridge_settle in fw_cpu
        end if;
    end process;
    -- Closes at once on reset, clock or no clock.

    -- A reset of the C128 ends the takeover, but until the firmware has noticed,
    -- its orders to stop the host and run the core still stand. Obeying them as
    -- the line rises disturbs the Z80, which starts a C128. So stay in reset
    -- until the firmware lets the host go, or for 300 ms if it never does. The
    -- firmware looks only every 50 ms or so: show it the reset for at least 100.
    process(clock)
    begin
        if rising_edge(clock) then
            if rstn_c = '0' then
                hold_time <= (others => '0');
            elsif reset_hold = '1' then
                hold_time <= hold_time + 1;
            end if;
            if rstn_c = '0' and host_stop_ctrl = '1' then
                reset_hold <= '1';
                reset_seen <= '1';
            elsif rstn_c = '1' then
                if hold_time = g_clock_hz / 10 then
                    reset_seen <= '0';
                end if;
                if host_stop_ctrl = '0' or hold_time = g_clock_hz / 10 * 3 then
                    reset_hold <= '0';
                    reset_seen <= '0';
                end if;
            end if;
            if reset = '1' then
                reset_hold <= '0';
                reset_seen <= '0';
            end if;
        end if;
    end process;
    gate_open   <= fw_gate and armed and not reset;
    buffer_en   <= gate_open;
    phi2        <= not phi2_n;
    reset_in    <= not rstn_c or reset_seen;
    led         <= fw_led;
    slow        <= speed_led_pipe(1);

    i_cpu: entity work.fw_cpu
        generic map ( g_reset_clocks => g_reset_clocks )
        port map (
            clock => clock, reset => reset,
            fw_waitrequest => fw_waitrequest, fw_readdata => fw_readdata,
            fw_readdatavalid => fw_readdatavalid, fw_writedata => fw_writedata,
            fw_address => fw_address, fw_write => fw_write, fw_read => fw_read,
            fw_byteenable => fw_byteenable, status => status, pc => fw_pc, armed => armed,
            host_reset => host_reset,
            gate => fw_gate, ddr_ready => ddr_cal_done, led => fw_led );

    status(31 downto 0)  <= addr_c & data_c & phi2_c & ba_c & rwn_c & rstn_c & irqn_c & nmin_c &
                            host_stopped & gate_open;
    status(63 downto 32) <= ddr_lock_losses & core_slow_mode & turbo_ctrl & turbo_tog & jiffy_slow &
                            btn_stable & ddr_read_diag(12 downto 10) & (ddr_read_diag(9) or ddr_read_diag(8)) &
                            c64_mode & core_running & core_halted & enable_scpu &
                            dma_busy & ddr_read_diag(7 downto 0);
    -- To tell what is stuck when it is stuck: tools/scpu.py status decodes this.
    status(95 downto 64) <= ddr_unanswered & fw_waitrequest & fw_mem_req.request & fw_dma_req.request &
                            bridge_dma_req.request & core_mem_req.request & core_once_req.request &
                            dma_owner & dma_read_pending & refresh_grant & refresh_period &
                            soft_reset & fw_pc when rising_edge(clock);
    status(223 downto 96) <= core_trace;

    -- The bridge holds a request until it is acknowledged, two clocks. The
    -- registers here act on every clock, some by counting pulses.
    process(fw_ddr_io_req, ddr_io_busy)
    begin
        ddr_io_req <= fw_ddr_io_req;
        ddr_io_req.read  <= fw_ddr_io_req.read and not ddr_io_busy;
        ddr_io_req.write <= fw_ddr_io_req.write and not ddr_io_busy;
    end process;
    process(clock)
    begin
        if rising_edge(clock) then
            ddr_io_busy <= (fw_ddr_io_req.read or fw_ddr_io_req.write) and not reset;
        end if;
    end process;
    fw_ddr_io_resp <= ddr_io_resp;

    i_once: entity work.request_once
        port map ( clock => clock, core_req => core_mem_req, mem_req => core_once_req,
                   mem_resp => core_mem_resp );
    i_mem_arb: entity work.mem_bus_arbiter_pri_32
        generic map (
            g_registered => false,
            g_ports      => 2)
        port map (
            clock   => clock,
            reset   => reset,
            inhibit => '0',
            reqs    => mem_reqs,
            resps   => mem_resps,
            req     => mem_req,
            resp    => mem_resp);
    mem_reqs(0)   <= fw_mem_req;
    mem_reqs(1)   <= core_once_req;
    fw_mem_resp   <= mem_resps(0);
    core_mem_resp <= mem_resps(1);

    port_wr_eq <= '1' when c64_mode = '0' and
                           rwn_tri  = '1' and
                           rwn_out  = '0' and
                           address_out = X"0001"
                  else '0';

    p_port_write: process(clock)
    begin
        if rising_edge(clock) then
            port_wr_hit <= port_wr_eq;
            if port_wr_hit = '1' then
                port_write_qual <= '1';
                port_wr_tail    <= "11";
            elsif port_wr_tail /= "00" then
                port_wr_tail    <= port_wr_tail - 1;
            else
                port_write_qual <= '0';
            end if;
        end if;
    end process;

    p_game_arm_reg: process(clock)
    begin
        if rising_edge(clock) then
            game_hold_q <= game_hold_i;
        end if;
    end process;

    arm_addr_eq <= '1' when addr_c = X"D1FF" else '0';

    host_wr_i <= (not rwn_c) and phi2_c and (not rwn_tri);

    p_arm_dbg: process(clock)
    begin
        if rising_edge(clock) then
            host_wr_d <= host_wr_i;
            match_d   <= host_wr_i and arm_addr_eq;
            pulse_d   <= arm_game_q;
            if host_wr_i = '1' and host_wr_d = '0' and dbg_hostwr /= 255 then
                dbg_hostwr <= dbg_hostwr + 1;
            end if;
            if (host_wr_i and arm_addr_eq) = '1' and match_d = '0'
               and dbg_match /= 255 then
                dbg_match <= dbg_match + 1;
            end if;
            if arm_game_q = '1' and pulse_d = '0' and dbg_pulse /= 255 then
                dbg_pulse <= dbg_pulse + 1;
            end if;
        end if;
    end process;

    debug_data <= std_logic_vector(dbg_hostwr) when debug_select = X"F0" else
                  std_logic_vector(dbg_match)  when debug_select = X"F1" else
                  std_logic_vector(dbg_pulse)  when debug_select = X"F2" else
                  jiffy_debug_status           when debug_select = X"F3" else
                  jiffy_debug_fifth            when debug_select = X"F4" else
                  jiffy_debug_ticks            when debug_select = X"F5" else
                  "000000" & reservation_test_mode
                                                when debug_select(7 downto 2) = "111001" else
                  core_debug_data;

    p_arm_pulse: process(clock)
    begin
        if rising_edge(clock) then
            arm_addr_hit <= wr_tail_ctrl(0)
                            and phi2_c and (not rwn_c) and (not rwn_tri)
                            and arm_addr_eq;
            if arm_addr_hit = '1' then
                arm_game_q <= '1';
                arm_tail   <= "11";
            elsif arm_tail /= "00" then
                arm_tail   <= arm_tail - 1;
            else
                arm_game_q <= '0';
            end if;
        end if;
    end process;

    game_static_req <= game_hold_q or arm_game_q or port_write_qual or
                       (dma_io_active and c64_mode and not host_c64_ctrl);
    game_raw_req <= dma_io_active and c64_mode and host_c64_ctrl;
    process(clock)
    begin
        if rising_edge(clock) then
            if reset = '1' then
                dma_owner <= "00";
                dma_read_pending <= '0';
            else
                if master_dma_resp.rack = '1' and master_dma_req.read_writen = '1' then
                    dma_read_pending <= '1';
                end if;
                if master_dma_resp.dack = '1' then
                    dma_read_pending <= '0';
                end if;
                case dma_owner is
                when "00" =>
                    if bridge_dma_req.request = '1' then
                        dma_owner <= "10";
                    elsif fw_dma_req.request = '1' then
                        dma_owner <= "01";
                    end if;
                when "01" =>
                    if fw_dma_req.request = '0' and dma_read_pending = '0' and
                       master_dma_resp.rack = '0' and master_dma_resp.dack = '0'
                    then
                        dma_owner <= "00";
                    end if;
                when others =>
                    if bridge_dma_req.request = '0' and dma_read_pending = '0' and
                       master_dma_resp.rack = '0' and master_dma_resp.dack = '0'
                    then
                        dma_owner <= "00";
                    end if;
                end case;
            end if;
        end if;
    end process;

    master_dma_req  <= fw_dma_req     when dma_owner = "01" else
                       bridge_dma_req when dma_owner = "10" else
                       c_dma_req_init;
    fw_dma_resp     <= master_dma_resp when dma_owner = "01" else c_dma_resp_init;
    bridge_dma_resp <= master_dma_resp when dma_owner = "10" else c_dma_resp_init;

    jiffy_io_done <= '1' when dma_owner = "10" and
        bridge_dma_req.io_cycle = '1' and
        ((bridge_dma_req.read_writen = '1' and bridge_dma_resp.dack = '1') or
         (bridge_dma_req.read_writen = '0' and bridge_dma_resp.rack = '1'))
        else '0';

    process(clock)
    begin
        if falling_edge(clock) then
            phi2_f <= phi2;
            ba_f   <= ba;
            rwn_f  <= rwn_i;
            addr_f <= addr_i;
            rstn_f <= rstn;
            irqn_f <= irqn;
            nmin_f <= nmin;
            data_f <= data_i;
        end if;

        if rising_edge(clock) then
            phi2_c <= phi2_f;
            ba_c   <= ba_f;
            rwn_c  <= rwn_f;
            addr_c <= addr_f;
            rstn_c <= rstn_f;
            irqn_c <= irqn_f;
            nmin_c <= nmin_f;
            data_c <= data_f;
        end if;
    end process;

    i_timing: entity work.slot_timing
        generic map (
            g_frequency => g_clock_hz)
        port map (
            clock          => clock,
            reset          => logic_reset,
            PHI2           => phi2_c,
            BA             => ba_c,
            serve_vic      => '0',
            serve_enable   => '0',
            serve_inhibit  => '0',
            timing_phi2    => "0111",
            timing_phi1    => "0111",
            edge_recover   => '1',
            allow_serve    => open,
            phi2_tick      => phi2_tick,
            phi2_fall      => phi2_fall,
            phi2_recovered => phi2_recovered,
            dma_data_out   => dma_data_out,
            clock_det      => open,
            vic_cycle      => vic_cycle,
            prepare_dma    => prepare_dma,
            refr_inhibit   => open,
            reqs_inhibit   => open,
            clear_inhibit  => '0',
            do_sample_addr => sample_addr,
            do_sample_io   => open,
            do_io_event    => io_event);

    i_master: entity work.slot_master_v4
        generic map (
            g_post_hold => 6, g_tap_c64_io => 3, g_tap_jiffy => 4, g_rwn_first_tap => 0,
            g_start_in_stopped_state => false)
        port map (
            clock          => clock,
            clock_2x       => clock_2x,
            reset          => logic_reset,
            DMAn           => dma_raw_n,
            BA             => ba_c,
            RWn_in         => rwn_c,
            RWn_out        => rwn_out,
            RWn_tri        => rwn_tri,
            C64_RWn_clamp  => open,
            ADDRESS_out    => address_out,
            ADDRESS_tri_h  => address_tri_h,
            ADDRESS_tri_l  => address_tri_l,
            DATA_in        => data_c,
            DATA_out       => data_out,
            DATA_tri       => data_tri,
            vic_cycle      => vic_cycle,
            dma_data_out   => dma_data_out,
            ba_writes      => '0',
            phi2_recovered => phi2_recovered,
            phi2_tick      => phi2_tick,
            prepare_dma    => prepare_dma,
            do_sample_addr => sample_addr,
            do_io_event    => io_event,
            reu_dma_n      => '1',
            cmd_if_freeze  => '0',
            refresh_due    => refresh_period,
            jiffy_critical => jiffy_critical,
            c64_io_early_read => host_c64_ctrl,
            c64_d011_read_tap => "010",
            c64_write_delay => "000",
            c64_rwn_delay   => "11",
            wr_tail        => wr_tail_ctrl,
            exrom_assert   => exrom_assert_i,
            game_hold      => game_hold_i,
            dma_req        => master_dma_req,
            dma_resp       => master_dma_resp,
            stop_cond      => "10",
            c64_stop       => host_stop_ctrl or request_stop,
            c64_stopped    => host_stopped,
            dma_io_active  => dma_io_active,
            c64_d011_write_pending => c64_d011_write_pending,
            dma_busy       => dma_busy);

    i_fw_bridge: entity work.scpu128_fw_bridge
        generic map (
            g_clock_hz => g_clock_hz)
        port map (
            clock            => clock,
            reset            => reset,
            fw_waitrequest   => fw_waitrequest,
            fw_readdata      => fw_readdata,
            fw_readdatavalid => fw_readdatavalid,
            fw_burstcount    => "1",
            fw_writedata     => fw_writedata,
            fw_address       => fw_address,
            fw_write         => fw_write,
            fw_read          => fw_read,
            fw_byteenable    => fw_byteenable,
            fw_debugaccess   => '0',
            mem_req          => fw_mem_req,
            mem_resp         => fw_mem_resp,
            ddr_io_req       => fw_ddr_io_req,
            ddr_io_resp      => fw_ddr_io_resp,
            dma_req          => fw_dma_req,
            dma_resp         => fw_dma_resp,
            ddr_init_done    => '1',
            ddr_cal_done     => ddr_cal_done,
            ddr_idle         => ddr_idle,
            c128_stopped     => host_stopped,
            c64_mode         => c64_mode,
            request_stop     => request_stop,
            active           => active,
            host_owned       => host_owned,
            core_running     => core_running,
            core_heartbeat   => core_hb,
            core_halted      => core_halted,
            reset_in         => reset_in,
            host_nmi         => host_nmi_ctrl,
            dma_rel_off      => dma_rel_off,
            wr_tail          => wr_tail_ctrl,
            vdcq_data        => vdcq_data,
            vdcq_we          => vdcq_we,
            debug_data       => debug_data_q,
            enable_scpu      => enable_scpu,
            soft_reset       => soft_reset,
            host_stop        => host_stop_ctrl,
            turbo            => turbo_fw,
            jiffy            => jiffy_fw,
            col80            => col80_ctrl,
            mirror_off       => mirror_off_ctrl,
            mmu_stall        => mmu_stall_ctrl,
            host_c64         => host_c64_ctrl,
            irq_mask         => irq_mask_ctrl,
            debug_select     => debug_select);

    i_refresh: entity work.dma_refresh_gen
        generic map (
            g_clock_freq => g_clock_hz)
        port map (
            clock       => clock,
            reset       => logic_reset,
            phi2_fall   => phi2_fall,
            dma_rel_win => dma_rel_win);

    i_jiffy_guard: entity work.jiffy_timing_guard
        port map (
            clock         => clock,
            reset         => logic_reset,
            enable        => enable_scpu,
            c128_mode     => not c64_mode,
            bulk_enable   => jiffy_bulk_enable,
            phi2_tick     => phi2_tick,
            io_done       => jiffy_io_done,
            io_read       => bridge_dma_req.read_writen,
            io_address    => std_logic_vector(bridge_dma_req.address),
            io_write_data => bridge_dma_req.data,
            io_read_data  => bridge_dma_resp.data,
            slow_force    => jiffy_slow,
            critical      => jiffy_critical,
            debug_status  => jiffy_debug_status,
            debug_fifth   => jiffy_debug_fifth,
            debug_ticks   => jiffy_debug_ticks);

    rel_off_eff <= dma_rel_off;

    i_refresh_reservation_control: entity work.refresh_reservation_control
        port map (
            clock            => clock,
            reset            => logic_reset,
            debug_select     => debug_select,
            rmw_reserve_in   => c64_slow_d011_rmw_intent,
            read_reserve_in  => c64_slow_io_read_intent,
            rmw_reserve_out  => c64_slow_d011_rmw_reserve,
            read_reserve_out => c64_slow_io_read_reserve,
            mode             => reservation_test_mode);

    i_refresh_interlock: entity work.dma_refresh_interlock
        generic map (
            g_rmw_max_age   => 8 )
        port map (
            clock           => clock,
            reset           => logic_reset,
            phi2_fall       => phi2_fall,
            dma_rel_win     => dma_rel_win,
            dma_rel_off     => rel_off_eff,
            request_pending => master_dma_req.request,
            host_stopped    => host_stopped,
            dma_busy        => dma_busy,
            phi2_recovered  => phi2_recovered,
            dma_data_out    => dma_data_out,
            jiffy_critical  => jiffy_critical,
            rmw_reserve     => c64_slow_d011_rmw_reserve,
            io_read_reserve => c64_slow_io_read_reserve,
            release_grant   => refresh_grant,
            refresh_period  => refresh_period,
            skip_count      => open);

    dma_pin_n <= '1' when dma_rel_win = '1' and refresh_grant = '1' and
                          host_stopped = '1' and dma_busy = '0'
                 else dma_raw_n;

    host_nmi_pin_n <= not host_nmi_ctrl;
    shadow_nmi_n <= '1' when host_nmi_ctrl = '1' or host_stopped = '0'
                    else nmin_c;

    i_bridge: entity work.scpu128_bridge
        generic map (
            g_clock_hz => g_clock_hz, g_register_access => true)
        port map (
            clock          => clock,
            reset          => logic_reset,
            enable         => enable_scpu,
            soft_reset     => soft_reset,
            host_stop      => host_stop_ctrl,
            c128_reset     => logic_reset,
            c128_stopped   => host_stopped,
            phi2_tick      => phi2_tick,
            phi2_fall      => phi2_fall,
            jiffy_slow     => jiffy_slow,
            jiffy_critical => jiffy_critical,
            trust_rom      => '1',
            phi2           => phi2_c,
            ba             => ba_c,
            irq_n          => irqn_c,
            nmi_n          => shadow_nmi_n,
            irq_mask       => irq_mask_ctrl,
            mirror_off     => mirror_off_ctrl,
            mmu_stall      => mmu_stall_ctrl,
            host_c64       => host_c64_ctrl,
            col80          => col80_ctrl,
            reg_echo       => '0',
            slot_req       => slot_req,
            slot_resp      => slot_resp,
            mem_req        => core_mem_req,
            mem_resp       => core_mem_resp,
            dma_req        => bridge_dma_req,
            dma_resp       => bridge_dma_resp,
            debug_select   => debug_select,
            debug_data     => core_debug_data,
            c64_mode_out   => c64_mode,
            turbo          => turbo_ctrl,
            jiffy          => jiffy_ctrl,
            iec_active_out => open,
            rom_slow_active => jiffy_bulk_enable,
            slow_mode_out  => core_slow_mode,
            request_stop   => request_stop,
            active         => active,
            host_owned     => host_owned,
            c64_slow_d011_rmw_intent => c64_slow_d011_rmw_intent,
            c64_slow_io_read_intent => c64_slow_io_read_intent,
            c64_slow_cpu_step => open,
            c64_slow_rdy_block => open,
            c64_slow_ba_block => open,
            trace_out      => core_trace,
            core_running   => core_running,
            core_heartbeat => core_hb,
            core_halted    => core_halted,
            vdcq_data      => vdcq_data,
            vdcq_we        => vdcq_we);

    process(clock)
    begin
        if rising_edge(clock) then
            btn_sync0 <= button;
            btn_sync1 <= btn_sync0;
            if btn_sync1 = btn_stable then
                btn_timer <= (others => '0');
            else
                btn_timer <= btn_timer + 1;
                if btn_timer = to_unsigned(800_000, btn_timer'length) then
                    btn_stable <= btn_sync1;
                    btn_timer  <= (others => '0');
                end if;
            end if;
            btn_prev <= btn_stable;
            if btn_prev(2) = '1' and btn_stable(2) = '0' and
               btn_stable(1) = '1' and btn_stable(0) = '1' then
                turbo_tog <= not turbo_tog;
            end if;
            if btn_prev(1) = '1' and btn_stable(1) = '0' and
               btn_stable(2) = '1' and btn_stable(0) = '1' then
                jiffy_tog <= not jiffy_tog;
            end if;
            turbo_ctrl <= turbo_fw xor turbo_tog;
            jiffy_ctrl <= jiffy_fw xor jiffy_tog;
            if reset = '1' then
                turbo_tog <= '0';
                jiffy_tog <= '0';
            end if;
        end if;
    end process;

    c64_rwn_owned <= host_c64_ctrl and host_stopped and not dma_pin_n;
    c64_write_active <= c64_rwn_owned and rwn_tri and not rwn_out;

    c64_addr_tri_h_eff <= address_tri_h or c64_d011_addr_early;
    c64_addr_tri_l_eff <= address_tri_l or c64_d011_addr_early;
    c64_data_tri_eff   <= data_tri or c64_d011_write_early;
    c64_rwn_tri_eff    <= rwn_tri or c64_d011_addr_early;
    c64_rwn_out_eff    <= '0' when c64_d011_write_early = '1' else rwn_out;

    p_c64_write_active: process(clock)
    begin
        if rising_edge(clock) then
            if logic_reset = '1' then
                c64_write_active_q <= '0';
                c64_d011_start_select <= "01";
            else
                c64_write_active_q <= c64_write_active;
                if debug_select(7 downto 2) = "110000" then
                    c64_d011_start_select <= debug_select(1 downto 0);
                else
                    c64_d011_start_select <= "01";
                end if;
            end if;
        end if;
    end process;

    i_c64_write_handoff: entity work.c64_write_handoff
        generic map (
            g_tap_d011_write => 5, g_tap_rwn_hold => 2, g_tap_bus_hold => 3)
        port map (
            clock_4x     => clock_4x,
            reset        => logic_reset,
            enable       => c64_rwn_owned,
            raw_phi2     => phi2,
            write_active => c64_write_active_q,
            delay_select => wr_tail_ctrl(4 downto 3),
            d011_pending => c64_d011_write_pending,
            d011_start_select => c64_d011_start_select,
            d011_addr_early => c64_d011_addr_early,
            d011_write_early => c64_d011_write_early,
            rwn_low_hold => c64_rwn_low_hold,
            bus_hold     => c64_bus_hold);

    p_speed_led: process(clock)
    begin
        if rising_edge(clock) then
            speed_led_pipe <= speed_led_pipe(0) & core_slow_mode;
        end if;
    end process;

    -- Open collector, but pushed high for a clock on release.
    process(clock)
    begin
        if rising_edge(clock) then
            dma_pin_q <= dma_pin_n;
            nmi_pin_q <= host_nmi_pin_n;
        end if;
    end process;
    dman_o  <= dma_pin_n;
    dman_oe <= gate_open and not (dma_pin_n and dma_pin_q);
    nmin_o  <= host_nmi_pin_n;
    nmin_oe <= gate_open and not (host_nmi_pin_n and nmi_pin_q);

    -- The final stage. In C64 mode the raw edge of phi2 itself ends a cycle:
    -- address and data stay only for bus_hold, and R/W is driven throughout.
    bus_low    <= gate_open and c64_bus_hold;
    addr_h_oe  <= gate_open and c64_addr_tri_h_eff;
    addr_l_oe  <= gate_open and c64_addr_tri_l_eff;
    data_hi_oe <= gate_open and c64_data_tri_eff;
    rwn_hi_oe  <= gate_open and c64_rwn_tri_eff;
    rwn_low    <= not c64_rwn_low_hold;
    game_low   <= gate_open and game_static_req;
    game_high  <= gate_open and (game_static_req or game_raw_req);

    r_addr: for i in 0 to 11 generate
        i_pin: entity work.pin_mux generic map ( g_invert => true )
            port map ( phi2_n, host_c64_ctrl, bus_low, addr_l_oe, addr_t(i) );
    end generate;
    r_addr_h: for i in 12 to 15 generate
        i_pin: entity work.pin_mux generic map ( g_invert => true )
            port map ( phi2_n, host_c64_ctrl, bus_low, addr_h_oe, addr_t(i) );
    end generate;
    r_data: for i in 0 to 7 generate
        i_pin: entity work.pin_mux generic map ( g_invert => true )
            port map ( phi2_n, host_c64_ctrl, bus_low, data_hi_oe, data_t(i) );
    end generate;
    i_rwn_t: entity work.pin_mux generic map ( g_invert => true )
        port map ( phi2_n, c64_rwn_owned, gate_open, rwn_hi_oe, rwn_t );
    i_rwn_o: entity work.pin_mux
        port map ( phi2_n, c64_rwn_owned, rwn_low, c64_rwn_out_eff, rwn_o );
    i_game_t: entity work.pin_mux generic map ( g_invert => true )
        port map ( phi2_n, '1', game_low, game_high, game_t );
    addr_o    <= address_out;
    data_o    <= data_out;
    exrom_low <= gate_open and (exrom_assert_i or port_write_qual);
end architecture;

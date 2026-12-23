library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.dma_bus_pkg.all;
use work.io_bus_pkg.all;
use work.mem_bus_pkg.all;
use work.slot_bus_pkg.all;

entity ultimate_scpu128_top is
    generic (
        g_takeover_cycles : natural := 125_000_000);
    port (
        RMII_REFCLK     : in    std_logic;
        BUTTON          : in    std_logic_vector(2 downto 0);
        LED_CARTn       : out   std_logic;

        SDRAM_CLK       : inout std_logic;
        SDRAM_CLKn      : inout std_logic;
        SDRAM_CKE       : out   std_logic;
        SDRAM_ODT       : out   std_logic;
        SDRAM_CSn       : out   std_logic;
        SDRAM_RASn      : out   std_logic;
        SDRAM_CASn      : out   std_logic;
        SDRAM_WEn       : out   std_logic;
        SDRAM_A         : out   std_logic_vector(13 downto 0);
        SDRAM_BA        : out   std_logic_vector(2 downto 0);
        SDRAM_DM        : inout std_logic;
        SDRAM_DQ        : inout std_logic_vector(7 downto 0);
        SDRAM_DQS       : inout std_logic;

        SLOT_PHI2       : in    std_logic;
        SLOT_RSTn       : in    std_logic;
        SLOT_BUFFER_ENn : out   std_logic;
        SLOT_ADDR       : inout std_logic_vector(15 downto 0);
        SLOT_DATA       : inout std_logic_vector(7 downto 0);
        SLOT_RWn        : inout std_logic;
        SLOT_IRQn       : inout std_logic;
        SLOT_NMIn       : inout std_logic;
        SLOT_BA         : in    std_logic;
        SLOT_DMAn       : out   std_logic;
        -- Cartridge decode lines. Open-collector on the bus: drive low or
        -- release. /GAME is asserted only during a DMA cycle marked as I/O
        -- (dma_io_active), selecting the Ultimax decode so the cycle reaches
        -- the real chipset even when the host's map has I/O banked out.
        -- Never driven at reset: /GAME low while the C128 resets would put
        -- the machine in C64 mode. /EXROM stays released (high) always -
        -- /GAME=0 with /EXROM=1 is the Ultimax configuration.
        SLOT_EXROMn     : out   std_logic;
        SLOT_GAMEn      : out   std_logic;

        -- Bank-1 config-flash SPI (persistent SCPU128 boot). Read-only inside the FPGA
        -- (flash_spi block): driven by the Nios loader while the handoff gate is CLOSED,
        -- and clamped inactive (CSn=1, SCK=0, no SELCK edge) once the gate OPENS so the
        -- runtime can never reach the flash. Pins reuse the Active-Serial config pins
        -- (see the AS/RBF + RESERVE_* settings in the QSF); locations per v3.15a.
        FLASH_CSn       : out   std_logic;
        FLASH_SCK       : out   std_logic;
        FLASH_MOSI      : out   std_logic;
        FLASH_MISO      : in    std_logic;
        FLASH_SEL       : out   std_logic := '0';
        FLASH_SELCK     : out   std_logic := '0');
end entity;

architecture rtl of ultimate_scpu128_top is
    component cycloneive_lcell_comb is
        generic (
            dont_touch    : string := "off";
            lpm_hint      : string := "UNUSED";
            lpm_type      : string := "cycloneive_lcell_comb";
            lut_mask      : std_logic_vector(15 downto 0) := X"0000";
            sum_lutc_input: string := "datac");
        port (
            cin    : in  std_logic := '0';
            combout: out std_logic;
            cout   : out std_logic;
            dataa  : in  std_logic := '0';
            datab  : in  std_logic := '0';
            datac  : in  std_logic := '0';
            datad  : in  std_logic := '0');
    end component;

    component ultimate_scpu_nios is
        port (
            clk_clk          : in  std_logic;
            flash_csn        : out std_logic;
            flash_sck        : out std_logic;
            flash_mosi       : out std_logic;
            flash_miso       : in  std_logic;
            flash_sel        : out std_logic;
            flash_selck      : out std_logic;
            fw_waitrequest   : in  std_logic;
            fw_readdata      : in  std_logic_vector(31 downto 0);
            fw_readdatavalid : in  std_logic;
            fw_burstcount    : out std_logic_vector(0 downto 0);
            fw_writedata     : out std_logic_vector(31 downto 0);
            fw_address       : out std_logic_vector(25 downto 0);
            fw_write         : out std_logic;
            fw_read          : out std_logic;
            fw_byteenable    : out std_logic_vector(3 downto 0);
            fw_debugaccess   : out std_logic;
            gate_export      : out std_logic;
            led_export       : out std_logic;
            reset_reset_n    : in  std_logic);
    end component;

    signal reset_pipe     : std_logic_vector(2 downto 0) := (others => '0');
    signal button_reset_n : std_logic;
    signal ref_reset      : std_logic;
    signal reset          : std_logic;
    signal logic_reset    : std_logic;
    signal sys_clock      : std_logic;
    signal slot_clock_2x  : std_logic;
    signal slot_clock_4x  : std_logic;
    signal sys_reset      : std_logic;
    signal ddr_reset      : std_logic;
    signal nios_led       : std_logic;

    -- Persistent-boot handoff gate (fail closed). nios_gate comes from the Nios gate_pio
    -- (resetValue 0 = closed); the loader writes 1 only after every check passes. gate_open
    -- is forced low COMBINATIONALLY by ddr_reset (below) so no clock edge is needed to close.
    signal nios_gate      : std_logic;
    signal gate_open      : std_logic;
    -- Nios-side flash SPI (from the read-only flash_spi block), gated to the pins.
    signal flash_csn_i    : std_logic;
    signal flash_sck_i    : std_logic;
    signal flash_mosi_i   : std_logic;
    signal flash_sel_i    : std_logic;
    signal flash_selck_i  : std_logic;
    -- Host open-collector pusher outputs; tri-stated at the physical pin while gate closed.
    signal dma_oc_out     : std_logic;
    signal host_nmi_oc_out : std_logic;

    signal phi2_f, phi2_c : std_logic := '0';
    signal ba_f, ba_c     : std_logic := '0';
    signal rwn_f, rwn_c   : std_logic := '1';
    signal rstn_f, rstn_c : std_logic := '0';
    signal irqn_f, irqn_c : std_logic := '1';
    signal nmin_f, nmin_c : std_logic := '1';
    signal shadow_nmi_n   : std_logic := '1';
    signal data_f, data_c : std_logic_vector(7 downto 0) := (others => '1');

    signal enable_scpu    : std_logic := '0';
    signal soft_reset     : std_logic := '0';
    signal host_stop_ctrl : std_logic := '0';
    signal host_nmi_ctrl  : std_logic := '0';
    signal host_nmi_pin_n : std_logic;
    signal wr_tail_ctrl   : std_logic_vector(4 downto 0);
    signal exrom_assert_i : std_logic;
    signal game_hold_i    : std_logic;
    signal game_hold_q    : std_logic := '0';
    signal dma_rel_off    : std_logic := '0';
    -- NO REFRESH RELEASE IN C64 MODE.  See the note at the interlock.
    signal rel_off_eff    : std_logic;
    signal refresh_grant  : std_logic := '0';
    signal refresh_period : std_logic := '0';
    signal c64_slow_d011_rmw_intent : std_logic := '0';
    signal c64_slow_io_read_intent : std_logic := '0';
    signal c64_slow_d011_rmw_reserve : std_logic := '0';
    signal c64_slow_io_read_reserve : std_logic := '0';
    signal reservation_test_mode : std_logic_vector(1 downto 0) := "00";
    signal c64_slow_cpu_step : std_logic := '0';
    signal c64_slow_rdy_block : std_logic := '0';
    signal c64_slow_ba_block  : std_logic := '0';
    signal vsp_d012_read_done : std_logic := '0';
    signal vsp_d012_data      : std_logic_vector(7 downto 0) := X"00";
    signal jiffy_io_done  : std_logic := '0';
    signal jiffy_slow     : std_logic := '0';
    signal jiffy_critical : std_logic := '0';
    signal jiffy_bulk_enable : std_logic := '0';
    signal core_slow_mode : std_logic := '0';
    signal speed_led_pipe : std_logic_vector(1 downto 0) := (others => '0');
    signal jiffy_debug_status : std_logic_vector(7 downto 0) := (others => '0');
    signal jiffy_debug_fifth  : std_logic_vector(7 downto 0) := (others => '0');
    signal jiffy_debug_ticks  : std_logic_vector(7 downto 0) := (others => '0');
    signal vdcq_data      : std_logic_vector(31 downto 0);
    signal vdcq_we        : std_logic;
    signal turbo_ctrl     : std_logic := '1';
    signal jiffy_ctrl     : std_logic := '1';
    signal col80_ctrl     : std_logic := '1';
    signal mirror_off_ctrl: std_logic := '0';
    signal mmu_stall_ctrl : std_logic_vector(7 downto 0) := (others => '0');
    signal host_c64_ctrl  : std_logic := '0';
    signal irq_mask_ctrl  : std_logic := '0';
    signal host_stopped   : std_logic;

    -- Front-panel button toggles. The firmware drives turbo_fw/jiffy_fw; a
    -- button press XORs a toggle bit onto it. The toggle bits default to 0 so
    -- the power-on state is bit-identical to the firmware ctrl defaults.
    signal turbo_fw       : std_logic;
    signal jiffy_fw       : std_logic;
    signal turbo_tog      : std_logic := '0';
    signal jiffy_tog      : std_logic := '0';
    signal btn_sync0      : std_logic_vector(2 downto 0) := (others => '1');
    signal btn_sync1      : std_logic_vector(2 downto 0) := (others => '1');
    signal btn_stable     : std_logic_vector(2 downto 0) := (others => '1');
    signal btn_prev       : std_logic_vector(2 downto 0) := (others => '1');
    signal btn_timer      : unsigned(19 downto 0) := (others => '0');

    signal phi2_tick      : std_logic;
    signal phi2_fall      : std_logic;
    signal phi2_recovered : std_logic;
    signal dma_data_out   : std_logic;
    signal vic_cycle      : std_logic;
    signal prepare_dma    : std_logic;
    signal sample_addr    : std_logic;
    signal io_event       : std_logic;

    signal bridge_dma_req  : t_dma_req := c_dma_req_init;
    signal bridge_dma_resp : t_dma_resp := c_dma_resp_init;
    signal fw_dma_req      : t_dma_req := c_dma_req_init;
    signal fw_dma_resp     : t_dma_resp := c_dma_resp_init;
    signal master_dma_req  : t_dma_req := c_dma_req_init;
    signal master_dma_resp : t_dma_resp := c_dma_resp_init;
    -- DMA arbiter state: "00" free, "01" firmware bridge, "10" shadow core.
    signal dma_owner        : std_logic_vector(1 downto 0) := "00";
    signal dma_read_pending : std_logic := '0';
    signal dma_raw_n       : std_logic;
    signal dma_pin_n       : std_logic;
    signal dma_busy        : std_logic;
    signal dma_rel_win     : std_logic;
    signal dma_io_active   : std_logic;

    signal address_out   : std_logic_vector(15 downto 0);
    signal address_tri_h : std_logic;
    signal address_tri_l : std_logic;
    signal data_out      : std_logic_vector(7 downto 0);
    signal data_tri      : std_logic;
    signal rwn_out       : std_logic;
    signal rwn_tri       : std_logic;
    signal c64_rwn_clamp : std_logic;
    signal slot_addr_oe  : std_logic_vector(15 downto 0);
    signal slot_data_oe  : std_logic_vector(7 downto 0);
    signal slot_rwn_oe   : std_logic;
    signal slot_rwn_value : std_logic;
    signal c64_rwn_owned  : std_logic;
    signal c64_write_active : std_logic;
    signal c64_write_active_q : std_logic := '0';
    signal c64_rwn_low_hold : std_logic;
    signal c64_bus_hold     : std_logic;
    signal c64_d011_write_pending : std_logic := '0';
    signal c64_d011_start_select  : std_logic_vector(1 downto 0) := "01";
    signal c64_d011_addr_early    : std_logic := '0';
    signal c64_d011_write_early   : std_logic := '0';
    signal c64_addr_tri_h_eff     : std_logic;
    signal c64_addr_tri_l_eff     : std_logic;
    signal c64_data_tri_eff       : std_logic;
    signal c64_rwn_tri_eff        : std_logic;
    signal c64_rwn_out_eff        : std_logic;
    signal game_static_req : std_logic;
    signal game_raw_req    : std_logic;
    signal slot_game_oe    : std_logic;

    signal addr_f        : std_logic_vector(15 downto 0) := (others => '0');
    signal addr_c        : std_logic_vector(15 downto 0) := (others => '0');
    signal arm_addr_eq   : std_logic;
    signal arm_addr_hit  : std_logic := '0';
    signal arm_game_q    : std_logic := '0';
    signal port_write_qual : std_logic := '0';
    signal port_wr_eq    : std_logic;
    signal port_wr_hit   : std_logic := '0';
    signal port_wr_tail  : unsigned(1 downto 0) := "00";
    signal arm_tail      : unsigned(1 downto 0) := (others => '0');

    signal slot_req      : t_slot_req := c_slot_req_init;
    signal slot_resp     : t_slot_resp;
    signal mem_req       : t_mem_req_32;
    signal mem_resp      : t_mem_resp_32 := c_mem_resp_32_init;
    signal mem_reqs      : t_mem_req_32_array(0 to 1);
    signal mem_resps     : t_mem_resp_32_array(0 to 1);
    signal fw_mem_req    : t_mem_req_32 := c_mem_req_32_init;
    signal fw_mem_resp   : t_mem_resp_32 := c_mem_resp_32_init;
    signal core_mem_req  : t_mem_req_32 := c_mem_req_32_init;
    signal core_mem_resp : t_mem_resp_32 := c_mem_resp_32_init;
    signal ddr_io_req    : t_io_req := c_io_req_init;
    signal ddr_io_resp   : t_io_resp;
    signal fw_ddr_io_req   : t_io_req := c_io_req_init;
    signal fw_ddr_io_resp  : t_io_resp := c_io_resp_stub;
    signal ddr_idle      : std_logic;
    signal ddr_cal_done  : std_logic;
    signal ddr_init_done : std_logic;
    signal debug_select  : std_logic_vector(7 downto 0) := X"00";
    signal debug_data    : std_logic_vector(7 downto 0);
    signal core_debug_data : std_logic_vector(7 downto 0);
    signal vsp_irq_debug_data : std_logic_vector(7 downto 0);

    signal dbg_hostwr    : unsigned(7 downto 0) := (others => '0');
    signal dbg_match     : unsigned(7 downto 0) := (others => '0');
    signal dbg_pulse     : unsigned(7 downto 0) := (others => '0');
    signal host_wr_i     : std_logic := '0';
    signal host_wr_d     : std_logic := '0';
    signal match_d       : std_logic := '0';
    signal pulse_d       : std_logic := '0';
    signal c64_mode      : std_logic;
    signal request_stop  : std_logic;
    signal active        : std_logic;
    signal host_owned    : std_logic;
    signal core_running  : std_logic;
    signal core_hb       : std_logic;
    signal core_halted   : std_logic;
    signal fw_waitrequest   : std_logic;
    signal fw_readdata      : std_logic_vector(31 downto 0);
    signal fw_readdatavalid : std_logic;
    signal fw_burstcount    : std_logic_vector(0 downto 0);
    signal fw_writedata     : std_logic_vector(31 downto 0);
    signal fw_address       : std_logic_vector(25 downto 0);
    signal fw_write         : std_logic;
    signal fw_read          : std_logic;
    signal fw_byteenable    : std_logic_vector(3 downto 0);
    signal fw_debugaccess   : std_logic;

    attribute preserve : boolean;
    attribute preserve of c64_write_active_q : signal is true;
begin
    port_wr_eq <= '1' when c64_mode = '0' and
                           rwn_tri  = '1' and
                           rwn_out  = '0' and
                           address_out = X"0001"
                  else '0';

    p_port_write: process(sys_clock)
    begin
        if rising_edge(sys_clock) then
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

    -- io-marked DMA cycles pull /GAME (see the port comment)
    -- Released (high-Z) while the gate is closed; otherwise the accepted driver.
    SLOT_EXROMn <= 'Z' when gate_open = '0' else
                   '0' when exrom_assert_i = '1'
                            or port_write_qual = '1'
                   else 'Z';
    p_game_arm_reg: process(sys_clock)
    begin
        if rising_edge(sys_clock) then
            game_hold_q <= game_hold_i;
        end if;
    end process;

    arm_addr_eq <= '1' when addr_c = X"D1FF" else '0';

    host_wr_i <= (not rwn_c) and phi2_c and (not rwn_tri);

    p_arm_dbg: process(sys_clock)
    begin
        if rising_edge(sys_clock) then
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
                  vsp_irq_debug_data            when debug_select(7 downto 4) = X"7" else
                  core_debug_data;

    p_arm_pulse: process(sys_clock)
    begin
        if rising_edge(sys_clock) then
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
    button_reset_n <= '0' when BUTTON = "000" else '1';
    ref_reset <= not button_reset_n;

    i_nios: ultimate_scpu_nios
        port map (
            clk_clk          => sys_clock,
            flash_csn        => flash_csn_i,
            flash_sck        => flash_sck_i,
            flash_mosi       => flash_mosi_i,
            flash_miso       => FLASH_MISO,
            flash_sel        => flash_sel_i,
            flash_selck      => flash_selck_i,
            fw_waitrequest   => fw_waitrequest,
            fw_readdata      => fw_readdata,
            fw_readdatavalid => fw_readdatavalid,
            fw_burstcount    => fw_burstcount,
            fw_writedata     => fw_writedata,
            fw_address       => fw_address,
            fw_write         => fw_write,
            fw_read          => fw_read,
            fw_byteenable    => fw_byteenable,
            fw_debugaccess   => fw_debugaccess,
            gate_export      => nios_gate,
            led_export       => nios_led,
            -- The Nios survives a C128 reset (like the old U2+ CPU); only the
            -- power/DDR reset restarts it. The C128 line is exposed to firmware
            -- as the reset_in status bit instead.
            reset_reset_n    => not ddr_reset);

    -- Fail-closed gate: ddr_reset forces gate_open low COMBINATIONALLY, so asserting reset
    -- closes the gate with no dependence on sys_clock running (a stopped/absent PLL cannot
    -- leave an already-open gate open). nios_gate is produced in this same sys_clock domain
    -- by gate_pio (resetValue 0), so no extra synchronizer is needed.
    gate_open <= nios_gate and not ddr_reset;

    -- Physical Bank-1 flash SPI: live only while the gate is closed (the loader owns it).
    -- Once gate_open='1' the interface is clamped inactive so the runtime cannot reach the
    -- flash: CSn deasserted, SCK/MOSI low, and no SELCK edge (the external bank latch holds).
    FLASH_CSn   <= flash_csn_i   when gate_open = '0' else '1';
    FLASH_SCK   <= flash_sck_i   when gate_open = '0' else '0';
    FLASH_MOSI  <= flash_mosi_i  when gate_open = '0' else '0';
    FLASH_SEL   <= flash_sel_i   when gate_open = '0' else '0';
    FLASH_SELCK <= flash_selck_i when gate_open = '0' else '0';

    process(sys_clock)
    begin
        if rising_edge(sys_clock) then
            if sys_reset = '1' or button_reset_n = '0' then
                reset_pipe <= (others => '0');
            else
                reset_pipe <= reset_pipe(1 downto 0) & '1';
            end if;
        end if;
    end process;

    reset <= not reset_pipe(2);
    ddr_reset <= reset or sys_reset;
    logic_reset <= ddr_reset or not rstn_c;

    i_memphy: entity work.ddr2_ctrl_fast
        port map (
            ref_clock    => RMII_REFCLK,
            ref_reset    => ref_reset,
            sys_clock_o  => sys_clock,
            sys_reset_o  => sys_reset,
            user_clock_1 => slot_clock_2x,
            user_clock_2 => slot_clock_4x,
            user_clock_3 => open,
            clock        => sys_clock,
            reset        => ddr_reset,
            io_req       => ddr_io_req,
            io_resp      => ddr_io_resp,
            inhibit      => '0',
            is_idle      => ddr_idle,
            cal_done     => ddr_cal_done,
            req          => mem_req,
            resp         => mem_resp,
            SDRAM_CLK    => SDRAM_CLK,
            SDRAM_CLKn   => SDRAM_CLKn,
            SDRAM_CKE    => SDRAM_CKE,
            SDRAM_ODT    => SDRAM_ODT,
            SDRAM_CSn    => SDRAM_CSn,
            SDRAM_RASn   => SDRAM_RASn,
            SDRAM_CASn   => SDRAM_CASn,
            SDRAM_WEn    => SDRAM_WEn,
            SDRAM_A      => SDRAM_A,
            SDRAM_BA     => SDRAM_BA,
            SDRAM_DM     => SDRAM_DM,
            SDRAM_DQ     => SDRAM_DQ,
            SDRAM_DQS    => SDRAM_DQS);

    -- DDR initialization and phase calibration are done by the boot firmware.
    -- The tiny hardware sequencer matched simulation but did not complete on
    -- silicon, which kept firmware permanently away from the phase registers.
    ddr_init_done <= not ddr_reset;
    ddr_io_req <= fw_ddr_io_req;
    fw_ddr_io_resp <= ddr_io_resp;

    i_mem_arb: entity work.mem_bus_arbiter_pri_32
        generic map (
            g_registered => false,
            g_ports      => 2)
        port map (
            clock   => sys_clock,
            reset   => ddr_reset,
            inhibit => '0',
            reqs    => mem_reqs,
            resps   => mem_resps,
            req     => mem_req,
            resp    => mem_resp);

    mem_reqs(0) <= fw_mem_req;
    mem_reqs(1) <= core_mem_req;
    fw_mem_resp <= mem_resps(0);
    core_mem_resp <= mem_resps(1);

    -- DMA ARBITER WITH A LOCK. This used to be a plain priority mux with both
    -- requesters wired to the same response: a firmware request raised while
    -- a core cycle was in flight stole the master mid-cycle, and the core took
    -- the firmware cycle's acknowledge and data as its own. Seen as the KERNAL
    -- reading a garbage CIA keyboard column and BREAKing the running program
    -- whenever the probe hammered host RAM, as mirror writes lost under the
    -- same traffic, and as 80-column stalls, where the runtime DMAs (plant,
    -- stream, DONE flag) while the shadow runs. Now the first requester owns
    -- the master until its transaction is complete (physical-cycle rack for a
    -- write, dack for a read) and only the owner sees the responses; the core goes first
    -- when both ask in the same clock, because its wait stalls the 65816.
    process(sys_clock)
    begin
        if rising_edge(sys_clock) then
            if ddr_reset = '1' then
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

    -- Observe completed CPU I/O cycles at the arbiter boundary. Reads finish
    -- on dack; writes have no dack and rack only when their physical cycle
    -- starts. io_cycle excludes RAM
    -- mirror traffic that happens to use the same 16-bit address.
    jiffy_io_done <= '1' when dma_owner = "10" and
        bridge_dma_req.io_cycle = '1' and
        ((bridge_dma_req.read_writen = '1' and bridge_dma_resp.dack = '1') or
         (bridge_dma_req.read_writen = '0' and bridge_dma_resp.rack = '1'))
        else '0';

    p_vsp_d012_complete: process(sys_clock)
    begin
        if rising_edge(sys_clock) then
            vsp_d012_read_done <= '0';
            if ddr_reset = '1' then
                vsp_d012_data <= X"00";
            elsif dma_owner = "10" and
                  bridge_dma_req.read_writen = '1' and
                  bridge_dma_req.io_cycle = '1' and
                  bridge_dma_req.address = X"D012" and
                  bridge_dma_resp.dack = '1'
            then
                vsp_d012_read_done <= '1';
                vsp_d012_data <= bridge_dma_resp.data;
            end if;
        end if;
    end process;

    process(sys_clock)
    begin
        if falling_edge(sys_clock) then
            phi2_f <= SLOT_PHI2;
            ba_f   <= SLOT_BA;
            rwn_f  <= SLOT_RWn;
            addr_f <= SLOT_ADDR;
            rstn_f <= SLOT_RSTn;
            irqn_f <= SLOT_IRQn;
            nmin_f <= SLOT_NMIn;
            data_f <= SLOT_DATA;
        end if;

        if rising_edge(sys_clock) then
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
            g_frequency => 62_500_000)
        port map (
            clock          => sys_clock,
            reset          => logic_reset,
            PHI2           => phi2_c,
            BA             => ba_c,
            serve_vic      => '0',
            serve_enable   => '0',
            serve_inhibit  => '0',
            timing_phi2    => "1001",
            timing_phi1    => "1001",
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
            g_start_in_stopped_state => false)
        port map (
            clock          => sys_clock,
            clock_2x       => slot_clock_2x,
            reset          => logic_reset,
            DMAn           => dma_raw_n,
            BA             => ba_c,
            RWn_in         => rwn_c,
            RWn_out        => rwn_out,
            RWn_tri        => rwn_tri,
            C64_RWn_clamp  => c64_rwn_clamp,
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
            -- Keep the established data launch and the +44 ns R/W start from
            -- the strongest real-game recovery candidate. AUX bits 7:6
            -- select only the post-fall write handoff below.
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
        port map (
            clock            => sys_clock,
            reset            => ddr_reset,
            fw_waitrequest   => fw_waitrequest,
            fw_readdata      => fw_readdata,
            fw_readdatavalid => fw_readdatavalid,
            fw_burstcount    => fw_burstcount,
            fw_writedata     => fw_writedata,
            fw_address       => fw_address,
            fw_write         => fw_write,
            fw_read          => fw_read,
            fw_byteenable    => fw_byteenable,
            fw_debugaccess   => fw_debugaccess,
            mem_req          => fw_mem_req,
            mem_resp         => fw_mem_resp,
            ddr_io_req       => fw_ddr_io_req,
            ddr_io_resp      => fw_ddr_io_resp,
            dma_req          => fw_dma_req,
            dma_resp         => fw_dma_resp,
            ddr_init_done    => ddr_init_done,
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
            reset_in         => not rstn_c,
            host_nmi         => host_nmi_ctrl,
            dma_rel_off      => dma_rel_off,
            wr_tail          => wr_tail_ctrl,
            vdcq_data        => vdcq_data,
            vdcq_we          => vdcq_we,
            debug_data       => debug_data,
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
            g_clock_freq => 62_500_000)
        port map (
            clock       => sys_clock,
            reset       => logic_reset,
            phi2_fall   => phi2_fall,
            dma_rel_win => dma_rel_win);

    i_jiffy_guard: entity work.jiffy_timing_guard
        port map (
            clock         => sys_clock,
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

    -- REFRESH WINDOW / DMA INTERLOCK. A DMA cycle accepted in the same PHI2
    -- period in which /DMA had been released for the host's DRAM refresh
    -- fought the returning 8502/MMU for the bus, and host RAM writes landed
    -- at garbled addresses. The interlock prevents that: decide at the window's
    -- start whether a request is pending (then no release), and a period that
    -- did release defers acceptance to the next one through the master's
    -- refresh_due. Never both in one period.
    --
    -- The refresh release now runs in BOTH C64 and C128 mode. It was formerly
    -- suppressed in C64 (rel_off_eff <= dma_rel_off OR host_c64_ctrl) on the
    -- belief that the VIC refreshes C64 DRAM by itself. That belief is wrong:
    -- holding /DMA asserted continuously through an accelerator takeover starves
    -- C128 DRAM refresh in C64 mode too - a motherboard-level property (see
    -- temp/reference/scpu-emu/Docs/SuperCPU128/c128-dma-refresh-findings.md; the
    -- schematic-310378 self-refresh model is measured false there). With the
    -- release suppressed, C64 display DRAM decayed under sustained takeover and
    -- games showed progressive screen rot. (The predecessor RAD board measured
    -- odd cells railing to $FF; our JTAG data localized the decay to the same
    -- suspect rows but did not separately confirm that polarity.)
    --
    -- MEASURED with the release ENABLED (2026-09-16, SOF deef1cb3): a held-instant
    -- idle-retention SCREENING test went from 82 newly-bad suspect bytes / 30 s
    -- (suppressed) to 0 (enabled), independently re-verified. Metal Dust / 3D Pool
    -- / Leaderboard Golf / Stunt Car Racer ran clean; Test Drive showed minor
    -- unlocalized sparkles; D/G + JiffyDOS intact; C128 a screening pass (visual +
    -- TI$). The former screen-rot SYMPTOM was not reproduced here - a screening
    -- result, NOT a new physical proof: the interlock and the RAD "sub-cycle
    -- release keeps the 8502 parked" finding are predecessor context, and the same
    -- interlock was present in the historical re-enable failure. STILL OUTSTANDING:
    -- sparse/posted-write + reentry integrity, checksum-verified Jiffy bulk (both
    -- modes), C128 40/80 benchmarks, and a Test Drive sparkle A/B. AUX_DMA_REL_OFF
    -- still kills the release in both modes and stays must-not-ship (C128's
    -- measured window and the JiffyDOS timing work depend on the release).
    --
    -- TIMING CAVEAT: enabling the C64 release tightens the SLOT_PHI2 -> SLOT_ADDR
    -- combinational arc (a37a708b's same worst path was +0.137; the mechanism -
    -- OE-LUT un-pruning vs placement congestion - is not yet isolated). This closes
    -- at +0.086 ns (Slow 85C setup) on SEED 1 only - 2/10 seeds pass. Nonnegative
    -- at every corner, but thin: a margin-hardening pass (keep c64_bus_hold off the
    -- PHI2->pin arc) is a pending follow-up, and rebuilds are seed-sensitive.
    rel_off_eff <= dma_rel_off;

    i_refresh_reservation_control: entity work.refresh_reservation_control
        port map (
            clock            => sys_clock,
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
            clock           => sys_clock,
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

    -- The pusher tracks the raw signal (its 1-clock active-high release push and its
    -- power-up state are irrelevant); the PHYSICAL /DMA pin is forced high-Z whenever the
    -- gate is closed, so reset/loader phases never actively drive the host line.
    i_dma_pin: entity work.oc_pusher
        port map (
            clock  => sys_clock,
            sig_in => dma_pin_n,
            oc_out => dma_oc_out);
    SLOT_DMAn <= dma_oc_out when gate_open = '1' else 'Z';

    -- Firmware-driven host /NMI (open collector), used to re-enter the
    -- parked 8502 for VDC hand-offs. Those pulses must not also interrupt
    -- the shadow; while the physical host is released the shadow is frozen.
    host_nmi_pin_n <= not host_nmi_ctrl;
    -- Same fail-closed treatment as /DMA: pusher tracks the raw signal, physical /NMI pin
    -- forced high-Z while the gate is closed.
    i_nmi_pin: entity work.oc_pusher
        port map (
            clock  => sys_clock,
            sig_in => host_nmi_pin_n,
            oc_out => host_nmi_oc_out);
    SLOT_NMIn <= host_nmi_oc_out when gate_open = '1' else 'Z';

    shadow_nmi_n <= '1' when host_nmi_ctrl = '1' or host_stopped = '0'
                    else nmin_c;

    i_bridge: entity work.scpu128_bridge
        port map (
            clock          => sys_clock,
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
            -- CMD DOS 2.04 enters its serial wrappers through $E300/$E31D,
            -- which write $D072 before calling the cycle-counted byte
            -- routines and clear the mode through $D0B2 on exit. Follow that
            -- scoped ROM request; the broad $DD00 watchdog must not slow the
            -- BASIC work between directory bytes.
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
            c64_slow_cpu_step => c64_slow_cpu_step,
            c64_slow_rdy_block => c64_slow_rdy_block,
            c64_slow_ba_block => c64_slow_ba_block,
            core_running   => core_running,
            core_heartbeat => core_hb,
            core_halted    => core_halted,
            vdcq_data      => vdcq_data,
            vdcq_we        => vdcq_we);

    -- Front-panel buttons (active low), debounced ~16 ms. BUTTON2 toggles
    -- turbo, BUTTON1 toggles jiffy, but only on a clean single-button press so
    -- the all-three reset combo never toggles them. XORed onto the firmware
    -- bits below; default toggles are 0 so power-on matches firmware exactly.
    process(sys_clock)
    begin
        if rising_edge(sys_clock) then
            btn_sync0 <= BUTTON;
            btn_sync1 <= btn_sync0;
            if btn_sync1 = btn_stable then
                btn_timer <= (others => '0');
            else
                btn_timer <= btn_timer + 1;
                if btn_timer = to_unsigned(1_000_000, btn_timer'length) then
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
            -- Registered so the toggle XOR adds no combinational delay into
            -- the turbo/jiffy fanout (turbo feeds the CPU clock-enable cone).
            turbo_ctrl <= turbo_fw xor turbo_tog;
            jiffy_ctrl <= jiffy_fw xor jiffy_tog;
            if ddr_reset = '1' then
                turbo_tog <= '0';
                jiffy_tog <= '0';
            end if;
        end if;
    end process;

    -- ADDR/DATA/RW buffer enable. While the handoff gate is closed the C128 bus is
    -- isolated (BUFFER_ENn=1); normal operation (BUFFER_ENn=0) only once the gate opens.
    -- This is an enable, not in the PHI2->ADDR data cone; when gate_open='1' it is '0' as
    -- before, so the accepted timing is unperturbed.
    SLOT_BUFFER_ENn <= '0' when gate_open = '1' else '1';
    -- The real card retains a completed write briefly after raw PHI2 falls,
    -- raises R/W while the old address and byte remain stable, then releases
    -- the bus. Keep four bounded choices in one placement for hardware
    -- measurement. Reads still release directly at the raw edge.
    c64_rwn_owned <= host_c64_ctrl and host_stopped and not dma_pin_n;
    c64_write_active <= c64_rwn_owned and rwn_tri and not rwn_out;

    c64_addr_tri_h_eff <= address_tri_h or c64_d011_addr_early;
    c64_addr_tri_l_eff <= address_tri_l or c64_d011_addr_early;
    c64_data_tri_eff   <= data_tri or c64_d011_write_early;
    c64_rwn_tri_eff    <= rwn_tri or c64_d011_addr_early;
    c64_rwn_out_eff    <= '0' when c64_d011_write_early = '1' else rwn_out;

    -- Collapse the slot master's wide state decode in its native 62.5 MHz
    -- domain before the 250 MHz handoff sampler sees it. One source-clock
    -- latency is harmless during PHI2 high and keeps this related-clock
    -- crossing to a short register-to-register path.
    p_c64_write_active: process(sys_clock)
    begin
        if rising_edge(sys_clock) then
            if logic_reset = '1' then
                c64_write_active_q <= '0';
                c64_d011_start_select <= "01";
            else
                c64_write_active_q <= c64_write_active;
                -- $C0-$C3 select four neighboring raw-rise-relative D011
                -- starts. Decode in the 62.5 MHz source domain so only the
                -- two registered selector bits cross into the 250 MHz logic.
                if debug_select(7 downto 2) = "110000" then
                    c64_d011_start_select <= debug_select(1 downto 0);
                else
                    c64_d011_start_select <= "01";
                end if;
            end if;
        end if;
    end process;

    i_c64_write_handoff: entity work.c64_write_handoff
        port map (
            clock_4x     => slot_clock_4x,
            reset        => logic_reset,
            enable       => c64_rwn_owned,
            raw_phi2     => SLOT_PHI2,
            write_active => c64_write_active_q,
            delay_select => wr_tail_ctrl(4 downto 3),
            d011_pending => c64_d011_write_pending,
            d011_start_select => c64_d011_start_select,
            d011_addr_early => c64_d011_addr_early,
            d011_write_early => c64_d011_write_early,
            rwn_low_hold => c64_rwn_low_hold,
            bus_hold     => c64_bus_hold);

    -- Diagnostic-only: measure Mario's four physical D011 writes from the
    -- latest raster-IRQ edge in raw host periods. This is deliberately
    -- passive; none of its outputs feed ownership, timing, or CPU control.
    i_vsp_irq_observer: entity work.vsp_irq_observer
        port map (
            clock         => sys_clock,
            reset         => logic_reset,
            irq_n         => irqn_c,
            phi2_fall     => phi2_fall,
            d011_write    => c64_d011_write_early,
            d011_data     => data_out,
            d012_read_done => vsp_d012_read_done,
            d012_data      => vsp_d012_data,
            slow_cpu_step  => c64_slow_cpu_step,
            slow_rdy_block => c64_slow_rdy_block,
            slow_ba_block  => c64_slow_ba_block,
            debug_select  => debug_select,
            debug_data    => vsp_irq_debug_data);

    -- One preserved LUT per pin keeps the raw-edge/tail choice in the final
    -- output-enable stage. C128 remains a transparent pass-through.
    g_addr_raw_release: for i in 0 to 15 generate
        g_addr_high: if i >= 12 generate
            i_addr_oe: cycloneive_lcell_comb
                generic map (
                    dont_touch => "on",
                    lut_mask   => X"AEA2")
                port map (
                    dataa   => c64_addr_tri_h_eff,
                    datab   => host_c64_ctrl,
                    datac   => SLOT_PHI2,
                    datad   => c64_bus_hold,
                    cin     => '0',
                    combout => slot_addr_oe(i),
                    cout    => open);
        end generate;

        g_addr_low: if i < 12 generate
            i_addr_oe: cycloneive_lcell_comb
                generic map (
                    dont_touch => "on",
                    lut_mask   => X"AEA2")
                port map (
                    dataa   => c64_addr_tri_l_eff,
                    datab   => host_c64_ctrl,
                    datac   => SLOT_PHI2,
                    datad   => c64_bus_hold,
                    cin     => '0',
                    combout => slot_addr_oe(i),
                    cout    => open);
        end generate;

        SLOT_ADDR(i) <= address_out(i) when slot_addr_oe(i) = '1' else 'Z';
    end generate;

    g_data_raw_release: for i in 0 to 7 generate
        i_data_oe: cycloneive_lcell_comb
            generic map (
                dont_touch => "on",
                lut_mask   => X"AEA2")
            port map (
                dataa   => c64_data_tri_eff,
                datab   => host_c64_ctrl,
                datac   => SLOT_PHI2,
                datad   => c64_bus_hold,
                cin     => '0',
                combout => slot_data_oe(i),
                cout    => open);

        SLOT_DATA(i) <= data_out(i) when slot_data_oe(i) = '1' else 'Z';
    end generate;

    -- During C64 PHI2-low, keep R/W driven so the post-fall low-to-high
    -- transition cannot contain a floating interval. At the next raw rise an
    -- idle cycle releases it; active CPU phases retain the original rwn_tri.
    i_rwn_oe: cycloneive_lcell_comb
        generic map (
            dont_touch => "on",
            lut_mask   => X"AEAE")
        port map (
            dataa   => c64_rwn_tri_eff,
            datab   => c64_rwn_owned,
            datac   => SLOT_PHI2,
            datad   => '0',
            cin     => '0',
            combout => slot_rwn_oe,
            cout    => open);

    -- During raw PHI2 high, rwn_out contains the scheduled C64 direction.
    -- After the fall, retain low for the selected interval and then drive high
    -- before address/data release. Non-C64 cycles remain rwn_out unchanged.
    i_rwn_value: cycloneive_lcell_comb
        generic map (
            dont_touch => "on",
            lut_mask   => X"A2AE")
        port map (
            dataa   => c64_rwn_out_eff,
            datab   => c64_rwn_owned,
            datac   => SLOT_PHI2,
            datad   => c64_rwn_low_hold,
            cin     => '0',
            combout => slot_rwn_value,
            cout    => open);

    SLOT_RWn <= slot_rwn_value when slot_rwn_oe = '1' else 'Z';

    -- Keep raw PHI2 in the final /GAME stage. All mode/decode terms settle
    -- ahead of it, so C64 Ultimax decode releases with the other bus pins.
    i_game_oe: cycloneive_lcell_comb
        generic map (
            dont_touch => "on",
            lut_mask   => X"EAEA")
        port map (
            dataa   => game_static_req,
            datab   => game_raw_req,
            datac   => SLOT_PHI2,
            datad   => '0',
            cin     => '0',
            combout => slot_game_oe,
            cout    => open);

    -- Released (high-Z) while the gate is closed; otherwise the accepted phase-disciplined
    -- driver. slot_game_oe (the timing-critical term) is unchanged; gate_open only gates it.
    SLOT_GAMEn <= 'Z' when gate_open = '0' else
                  '0' when slot_game_oe = '1' else 'Z';
    SLOT_IRQn <= 'Z';

    -- Keep the physical LED route out of the CPU clock-enable placement cone.
    -- Two system clocks of indicator latency are invisible next to a PHI2 cycle.
    p_speed_led: process(sys_clock)
    begin
        if rising_edge(sys_clock) then
            speed_led_pipe <= speed_led_pipe(0) & core_slow_mode;
        end if;
    end process;

    -- The LED is active-low and follows the speed the CPU actually receives,
    -- including $D07A/$D07B, ROM, IEC, and Jiffy slow requests. Showing only
    -- turbo_ctrl made software-selected 1 MHz operation falsely appear Turbo.
    -- While the gate is closed the cartridge LED is a loader heartbeat (driven from the
    -- Nios led_pio, active-low); once the gate opens it reverts to the accepted speed
    -- indicator above.
    LED_CARTn <= speed_led_pipe(1) when gate_open = '1' else (not nios_led);
end architecture;

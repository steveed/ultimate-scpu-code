-- SuperCPU for the Ultimate II+L: pins, clocks and DDR2 around scpu_system.
--
-- Loading this drives nothing on the expansion port. The slot buffers and every
-- output stay off until tools/scpu.py arms it and the firmware opens the gate.
-- The one exception is the reset line, on a command of its own.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mem_bus_pkg.all;
use work.io_bus_pkg.all;

entity u2pl_scpu_top is
    port (
        RMII_REFCLK    : in  std_logic;
        CLOCK_50       : in  std_logic;

        -- The 74LV14 inverts PHI2: this pin is low while the CPU has the bus.
        SLOT_PHI2, SLOT_DOTCLK, SLOT_BA, SLOT_IRQn, SLOT_ROMHn, SLOT_ROMLn,
        SLOT_IO1n, SLOT_IO2n, SLOT_VCC, CAS_MOTOR, CAS_SENSE, CAS_READ, CAS_WRITE : in std_logic;
        SLOT_RSTn, SLOT_DMAn, SLOT_NMIn, SLOT_EXROMn, SLOT_GAMEn, SLOT_RWn : inout std_logic;
        SLOT_ADDR      : inout std_logic_vector(15 downto 0);
        SLOT_DATA      : inout std_logic_vector(7 downto 0);
        BUTTON         : in  std_logic_vector(2 downto 0);
        BOARD_REVn     : in  std_logic_vector(4 downto 0);

        SLOT_BUFFER_EN : out std_logic;  -- high enables the slot buffers
        SLOT_DRV_RST   : out std_logic;  -- high resets the host
        IEC_ATN_O      : out std_logic;  -- IEC: high pulls the line low
        IEC_DATA_O     : out std_logic;
        IEC_CLOCK_O    : out std_logic;
        IEC_RESET_O    : out std_logic;
        IEC_SRQ_O      : out std_logic;
        SPEAKER_ENABLE : out std_logic;
        ULPI_RESET     : out std_logic;  -- low holds the USB PHY in reset
        ETH_RESETn     : out std_logic;  -- the Ethernet PHY feeds RMII_REFCLK
        FLASH_CSn      : out std_logic;
        LED_DISKn      : out std_logic;
        LED_CARTn      : out std_logic;
        LED_SDACTn     : out std_logic;
        LED_MOTORn     : out std_logic;

        SDRAM_CLK      : out std_logic;
        SDRAM_CLKn     : out std_logic;
        SDRAM_CKE      : out std_logic;
        SDRAM_ODT      : out std_logic;
        SDRAM_CSn      : out std_logic;
        SDRAM_RASn     : out std_logic;
        SDRAM_CASn     : out std_logic;
        SDRAM_WEn      : out std_logic;
        SDRAM_A        : out std_logic_vector(13 downto 0);
        SDRAM_BA       : out std_logic_vector(2 downto 0);
        SDRAM_DM       : inout std_logic;
        SDRAM_DQ       : inout std_logic_vector(7 downto 0);
        SDRAM_DQS      : inout std_logic );
end entity;

architecture rtl of u2pl_scpu_top is
    signal start_clock, start_reset, mem_clock, mem_ready : std_logic;
    signal ctrl_clock, ctrl_reset, sys_clock, sys_reset   : std_logic;
    signal pll_restart, toggle_reset, toggle_check        : std_logic;
    signal phase_sel     : std_logic_vector(1 downto 0);
    signal phase_dir, phase_step, phase_loadreg : std_logic;

    signal mem_req, mem_req_2x   : t_mem_req_32;
    signal mem_resp, mem_resp_2x : t_mem_resp_32;
    signal inhibit_2x            : std_logic;
    signal read_sent, read_done  : std_logic := '0';
    signal unanswered            : unsigned(3 downto 0) := "0000";
    signal lock_losses           : unsigned(7 downto 0) := X"00";
    signal was_ready             : std_logic := '0';
    signal read_diag, read_diag_1x : std_logic_vector(12 downto 0) := (others => '0');
    signal unanswered_1x         : std_logic_vector(3 downto 0) := "0000";
    signal ddr_req   : t_io_req;
    signal ddr_resp  : t_io_resp;

    component BB
        port ( I, T : in std_logic; O : out std_logic; B : inout std_logic );
    end component;
    signal buffer_en, host_reset, system_reset, led, slow : std_logic;
    signal addr_i, addr_o, addr_t : std_logic_vector(15 downto 0);
    signal data_i, data_o, data_t : std_logic_vector(7 downto 0);
    signal rwn_i, rwn_o, rwn_t, dman_o, dman_oe, nmin_o, nmin_oe : std_logic;
    signal game_t, exrom_low, ddr_idle : std_logic;
begin
    SLOT_BUFFER_EN <= buffer_en;
    -- Both, as in the stock design: boards differ in which one does it.
    SLOT_DRV_RST   <= host_reset;
    SLOT_RSTn      <= '0' when host_reset = '1' else 'Z';
    IEC_ATN_O      <= '0';
    IEC_DATA_O     <= '0';
    IEC_CLOCK_O    <= '0';
    IEC_RESET_O    <= '0';
    IEC_SRQ_O      <= '0';
    SPEAKER_ENABLE <= '0';
    ULPI_RESET     <= '0';
    ETH_RESETn     <= '1';
    FLASH_CSn      <= '1';
    LED_DISKn      <= '1';
    LED_SDACTn     <= not mem_ready;
    LED_MOTORn     <= '1';
    LED_CARTn      <= slow when buffer_en = '1' else not led;

    system_reset <= sys_reset;

    i_startup: entity work.startup
        port map (
            ref_clock => RMII_REFCLK,
            phase_sel => phase_sel, phase_dir => phase_dir,
            phase_step => phase_step, phase_loadreg => phase_loadreg,
            start_clock => start_clock, start_reset => start_reset,
            mem_clock => mem_clock, mem_ready => mem_ready,
            ctrl_clock => ctrl_clock, ctrl_reset => ctrl_reset,
            restart => pll_restart, button => '0',
            sys_clock => sys_clock, sys_reset => sys_reset,
            audio_clock => open, audio_reset => open,
            eth_clock => open, eth_reset => open, clock_24 => open );

    i_system: entity work.scpu_system
        port map (
            clock => sys_clock, clock_2x => ctrl_clock, clock_4x => mem_clock,
            reset => system_reset,
            phi2_n => SLOT_PHI2, ba => SLOT_BA, rstn => SLOT_RSTn, rwn_i => rwn_i,
            irqn => SLOT_IRQn, nmin => SLOT_NMIn, addr_i => addr_i, data_i => data_i,
            addr_o => addr_o, addr_t => addr_t, data_o => data_o, data_t => data_t,
            rwn_o => rwn_o, rwn_t => rwn_t, dman_o => dman_o, dman_oe => dman_oe,
            nmin_o => nmin_o, nmin_oe => nmin_oe, game_t => game_t, exrom_low => exrom_low,
            buffer_en => buffer_en, host_reset => host_reset,
            mem_req => mem_req, mem_resp => mem_resp,
            ddr_io_req => ddr_req, ddr_io_resp => ddr_resp, ddr_idle => ddr_idle,
            ddr_unanswered => unanswered_1x, ddr_read_diag => read_diag_1x, ddr_lock_losses => std_logic_vector(lock_losses),
            button => BUTTON, led => led, slow => slow );

    -- As primitives, for an enable that needs no inverter on its way.
    r_addr: for i in SLOT_ADDR'range generate
        i_pad: BB port map ( I => addr_o(i), T => addr_t(i), O => addr_i(i), B => SLOT_ADDR(i) );
    end generate;
    r_data: for i in SLOT_DATA'range generate
        i_pad: BB port map ( I => data_o(i), T => data_t(i), O => data_i(i), B => SLOT_DATA(i) );
    end generate;
    i_rwn_pad:  BB port map ( I => rwn_o, T => rwn_t, O => rwn_i, B => SLOT_RWn );
    i_game_pad: BB port map ( I => '0', T => game_t, O => open, B => SLOT_GAMEn );
    SLOT_DMAn   <= dman_o when dman_oe = '1' else 'Z';
    SLOT_NMIn   <= nmin_o when nmin_oe = '1' else 'Z';
    SLOT_EXROMn <= '0' when exrom_low = '1' else 'Z';

    i_half_rate: entity work.memreq_halfrate2
        port map (
            clock_1x => sys_clock, clock_2x => ctrl_clock, reset_1x => sys_reset,
            phase_out => toggle_check, toggle_r_2x => toggle_reset,
            inhibit_1x => '0', mem_req_1x => mem_req, mem_resp_1x => mem_resp,
            inhibit_2x => inhibit_2x, mem_req_2x => mem_req_2x, mem_resp_2x => mem_resp_2x );

    -- Reads the DDR2 has not answered: 0 whenever nothing is under way, or one
    -- answer went missing (1) or was one too many (F).
    process(ctrl_clock)
    begin
        if rising_edge(ctrl_clock) then
            read_sent <= mem_req_2x.request and mem_req_2x.read_writen and mem_resp_2x.rack;
            read_done <= or mem_resp_2x.dack_tag;
            if ctrl_reset = '1' then
                unanswered <= "0000";
            elsif read_sent = '1' and read_done = '0' then
                unanswered <= unanswered + 1;
            elsif read_sent = '0' and read_done = '1' then
                unanswered <= unanswered - 1;
            end if;
        end if;
    end process;
    process(start_clock)
    begin
        if rising_edge(start_clock) then
            was_ready <= mem_ready;
            if was_ready = '1' and mem_ready = '0' and lock_losses /= 255 then
                lock_losses <= lock_losses + 1;
            end if;
        end if;
    end process;
    read_diag_1x  <= read_diag when rising_edge(sys_clock);
    unanswered_1x <= std_logic_vector(unanswered) when rising_edge(sys_clock);

    i_ddr2: entity work.ddr2_ctrl
        port map (
            start_clock => start_clock, start_reset => start_reset, start_ready => mem_ready,
            toggle_reset => toggle_reset, toggle_check => toggle_check,
            mem_clock => mem_clock, mem_clock_half => ctrl_clock,
            sys_clock => sys_clock, ctrl_clock => ctrl_clock, ctrl_reset => ctrl_reset,
            io_clock => sys_clock, io_reset => sys_reset,
            io_req => ddr_req, io_resp => ddr_resp,
            inhibit => inhibit_2x, is_idle => ddr_idle, read_diag => read_diag, reset_out => pll_restart,
            req => mem_req_2x, resp => mem_resp_2x,
            phase_sel => phase_sel, phase_dir => phase_dir,
            phase_step => phase_step, phase_loadreg => phase_loadreg,
            SDRAM_CLK => SDRAM_CLK, SDRAM_CLKn => SDRAM_CLKn, SDRAM_CKE => SDRAM_CKE,
            SDRAM_ODT => SDRAM_ODT, SDRAM_CSn => SDRAM_CSn, SDRAM_RASn => SDRAM_RASn,
            SDRAM_CASn => SDRAM_CASn, SDRAM_WEn => SDRAM_WEn,
            SDRAM_TEST1 => open, SDRAM_TEST2 => open,
            SDRAM_A => SDRAM_A, SDRAM_BA => SDRAM_BA,
            SDRAM_DM => SDRAM_DM, SDRAM_DQ => SDRAM_DQ, SDRAM_DQS => SDRAM_DQS );
end architecture;

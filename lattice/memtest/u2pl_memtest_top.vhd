-- DDR2 memory test for the Ultimate II+L.
--
-- Like the passive probe, never drives the expansion port: every bus signal is
-- an input, the slot buffers stay disabled and the host reset transistor stays
-- off. Results are read over JTAG with tools/read_memtest.py.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mem_bus_pkg.all;
use work.io_bus_pkg.all;

entity u2pl_memtest_top is
    port (
        RMII_REFCLK    : in  std_logic;
        CLOCK_50       : in  std_logic;

        SLOT_PHI2, SLOT_DOTCLK, SLOT_RSTn, SLOT_BA, SLOT_DMAn, SLOT_RWn, SLOT_IRQn,
        SLOT_NMIn, SLOT_EXROMn, SLOT_GAMEn, SLOT_ROMHn, SLOT_ROMLn, SLOT_IO1n,
        SLOT_IO2n, SLOT_VCC, CAS_MOTOR, CAS_SENSE, CAS_READ, CAS_WRITE : in std_logic;
        SLOT_ADDR      : in  std_logic_vector(15 downto 0);
        SLOT_DATA      : in  std_logic_vector(7 downto 0);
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

architecture rtl of u2pl_memtest_top is
    signal start_clock, start_reset, mem_clock, mem_ready : std_logic;
    signal ctrl_clock, ctrl_reset, sys_clock, sys_reset   : std_logic;
    signal pll_restart, toggle_reset, toggle_check        : std_logic;
    signal phase_sel     : std_logic_vector(1 downto 0);
    signal phase_dir, phase_step, phase_loadreg : std_logic;

    signal mem_req, mem_req_2x   : t_mem_req_32;
    signal mem_resp, mem_resp_2x : t_mem_resp_32;
    signal inhibit_2x            : std_logic;
    signal ddr_req   : t_io_req;
    signal ddr_resp  : t_io_resp;

    signal start_cnt : unsigned(23 downto 0) := (others => '0');
    signal sys_cnt   : unsigned(31 downto 0) := (others => '0');
    signal status    : std_logic_vector(127 downto 0);
begin
    SLOT_BUFFER_EN <= '0';
    SLOT_DRV_RST   <= '0';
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
    LED_CARTn      <= sys_cnt(24);      -- blinks once the system clock runs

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

    i_cpu: entity work.memtest_cpu
        port map (
            clock => sys_clock, reset => sys_reset,
            mem_req => mem_req, mem_resp => mem_resp,
            ddr_req => ddr_req, ddr_resp => ddr_resp, status => status );

    i_half_rate: entity work.memreq_halfrate2
        port map (
            clock_1x => sys_clock, clock_2x => ctrl_clock, reset_1x => sys_reset,
            phase_out => toggle_check, toggle_r_2x => toggle_reset,
            inhibit_1x => '0', mem_req_1x => mem_req, mem_resp_1x => mem_resp,
            inhibit_2x => inhibit_2x, mem_req_2x => mem_req_2x, mem_resp_2x => mem_resp_2x );

    i_ddr2: entity work.ddr2_ctrl
        port map (
            start_clock => start_clock, start_reset => start_reset, start_ready => mem_ready,
            toggle_reset => toggle_reset, toggle_check => toggle_check,
            mem_clock => mem_clock, mem_clock_half => ctrl_clock,
            sys_clock => sys_clock, ctrl_clock => ctrl_clock, ctrl_reset => ctrl_reset,
            io_clock => sys_clock, io_reset => sys_reset,
            io_req => ddr_req, io_resp => ddr_resp,
            inhibit => inhibit_2x, is_idle => open, reset_out => pll_restart,
            req => mem_req_2x, resp => mem_resp_2x,
            phase_sel => phase_sel, phase_dir => phase_dir,
            phase_step => phase_step, phase_loadreg => phase_loadreg,
            SDRAM_CLK => SDRAM_CLK, SDRAM_CLKn => SDRAM_CLKn, SDRAM_CKE => SDRAM_CKE,
            SDRAM_ODT => SDRAM_ODT, SDRAM_CSn => SDRAM_CSn, SDRAM_RASn => SDRAM_RASn,
            SDRAM_CASn => SDRAM_CASn, SDRAM_WEn => SDRAM_WEn,
            SDRAM_TEST1 => open, SDRAM_TEST2 => open,
            SDRAM_A => SDRAM_A, SDRAM_BA => SDRAM_BA,
            SDRAM_DM => SDRAM_DM, SDRAM_DQ => SDRAM_DQ, SDRAM_DQS => SDRAM_DQS );

    start_cnt <= start_cnt + 1 when rising_edge(start_clock);
    sys_cnt   <= sys_cnt + 1 when rising_edge(sys_clock);

    -- JTAG words F0..F3. Sampled asynchronously; for a human, not for logic.
    status(31 downto 0)   <= X"5" & '0' & sys_reset & start_reset & mem_ready &
                             std_logic_vector(start_cnt);
    status(63 downto 32)  <= std_logic_vector(sys_cnt);
    status(95 downto 64)  <= BUTTON & BOARD_REVn & SLOT_DATA & SLOT_ADDR;
    status(127 downto 96) <= X"000" & CLOCK_50 & SLOT_PHI2 & SLOT_DOTCLK & SLOT_RSTn &
                             SLOT_BA & SLOT_DMAn & SLOT_RWn & SLOT_IRQn & SLOT_NMIn &
                             SLOT_EXROMn & SLOT_GAMEn & SLOT_ROMHn & SLOT_ROMLn &
                             SLOT_IO1n & SLOT_IO2n & SLOT_VCC & CAS_MOTOR & CAS_SENSE &
                             CAS_READ & CAS_WRITE;
end architecture;

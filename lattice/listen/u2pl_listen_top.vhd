-- Listens to the C64/C128 expansion port on the Ultimate II+L.
--
-- Every bus signal is an input, so connecting the slot buffers cannot drive the
-- host. They stay disconnected until tools/read_bus.py asks for them.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
library ECP5U;
use ECP5U.components.all;

entity u2pl_listen_top is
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

        SLOT_BUFFER_EN : out std_logic;  -- high connects the port to the FPGA
        SLOT_DRV_RST   : out std_logic;  -- high resets the host
        IEC_ATN_O      : out std_logic;  -- IEC: high pulls the line low
        IEC_DATA_O     : out std_logic;
        IEC_CLOCK_O    : out std_logic;
        IEC_RESET_O    : out std_logic;
        IEC_SRQ_O      : out std_logic;
        SPEAKER_ENABLE : out std_logic;
        ULPI_RESET     : out std_logic;  -- low holds the USB PHY in reset
        ETH_RESETn     : out std_logic;  -- the Ethernet PHY feeds RMII_REFCLK
        SDRAM_CKE      : out std_logic;
        FLASH_CSn      : out std_logic;
        LED_DISKn      : out std_logic;
        LED_CARTn      : out std_logic;
        LED_SDACTn     : out std_logic;
        LED_MOTORn     : out std_logic );
end entity;

architecture rtl of u2pl_listen_top is
    signal clock, fb, buffer_en : std_logic;
    signal blink : unsigned(26 downto 0) := (others => '0');
    signal pins, extra : std_logic_vector(35 downto 0);
begin
    SLOT_BUFFER_EN <= buffer_en;
    SLOT_DRV_RST   <= '0';
    IEC_ATN_O      <= '0';
    IEC_DATA_O     <= '0';
    IEC_CLOCK_O    <= '0';
    IEC_RESET_O    <= '0';
    IEC_SRQ_O      <= '0';
    SPEAKER_ENABLE <= '0';
    ULPI_RESET     <= '0';
    ETH_RESETn     <= '1';
    SDRAM_CKE      <= '0';
    FLASH_CSn      <= '1';
    LED_DISKn      <= '1';
    LED_SDACTn     <= not buffer_en;    -- lit while the port is connected
    LED_MOTORn     <= '1';
    blink          <= blink + 1 when rising_edge(clock);
    LED_CARTn      <= blink(26);

    i_pll: EHXPLLL                      -- 50 MHz in, 600 MHz VCO, 100 MHz out
        generic map (
            CLKI_DIV => 1, CLKFB_DIV => 2, CLKOP_DIV => 6, CLKOP_CPHASE => 5,
            FEEDBK_PATH => "INT_OP" )
        port map (
            CLKI => RMII_REFCLK, CLKFB => fb, CLKINTFB => fb, CLKOP => clock,
            PHASESEL1 => '0', PHASESEL0 => '0', PHASEDIR => '0', PHASESTEP => '0',
            PHASELOADREG => '0', STDBY => '0', PLLWAKESYNC => '0', RST => '0',
            ENCLKOP => '0', ENCLKOS => '0', ENCLKOS2 => '0', ENCLKOS3 => '0',
            CLKOS => open, CLKOS2 => open, CLKOS3 => open, LOCK => open,
            INTLOCK => open, REFCLK => open );

    pins <= SLOT_GAMEn & SLOT_EXROMn & SLOT_NMIn & SLOT_IRQn &
            SLOT_IO2n & SLOT_IO1n & SLOT_ROMHn & SLOT_ROMLn & SLOT_BA & SLOT_RWn &
            SLOT_DOTCLK & SLOT_PHI2 & SLOT_DATA & SLOT_ADDR;
    extra <= X"00000" & '0' & CLOCK_50 & BOARD_REVn & BUTTON & CAS_WRITE & CAS_READ &
             CAS_SENSE & CAS_MOTOR & SLOT_DMAn & SLOT_VCC when SLOT_RSTn = '1' else
             X"80000" & '0' & CLOCK_50 & BOARD_REVn & BUTTON & CAS_WRITE & CAS_READ &
             CAS_SENSE & CAS_MOTOR & SLOT_DMAn & SLOT_VCC;

    i_listener: entity work.bus_listener
        port map ( clock => clock, pins => pins, extra => extra, buffer_en => buffer_en );
end architecture;

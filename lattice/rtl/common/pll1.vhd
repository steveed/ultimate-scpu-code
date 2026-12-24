-- Clocks for the Ultimate II+L from the 50 MHz RMII reference. Same ports and
-- frequencies as upstream's Diamond-generated pll1 (VCO 600 MHz).
library ieee;
use ieee.std_logic_1164.all;
library ECP5U;
use ECP5U.components.all;

entity pll1 is
    port (
        CLKI         : in  std_logic;
        PHASESEL     : in  std_logic_vector(1 downto 0);
        PHASEDIR     : in  std_logic;
        PHASESTEP    : in  std_logic;
        PHASELOADREG : in  std_logic;
        RST          : in  std_logic;
        ENCLKOS      : in  std_logic;
        ENCLKOS2     : in  std_logic;
        ENCLKOS3     : in  std_logic;
        CLKOP        : out std_logic;    -- 200 MHz memory clock
        CLKOS        : out std_logic;    -- 12.245 MHz audio
        CLKOS2       : out std_logic;    -- 50 MHz system clock, phase adjustable
        CLKOS3       : out std_logic;    -- 24 MHz USB
        LOCK         : out std_logic );
end entity;

architecture rtl of pll1 is
    signal fb : std_logic;
begin
    i_pll: EHXPLLL
        generic map (
            CLKI_DIV => 1, CLKFB_DIV => 4, FEEDBK_PATH => "INT_OP",
            CLKOP_DIV  => 3,  CLKOP_CPHASE  => 2,
            CLKOS_DIV  => 49, CLKOS_CPHASE  => 48,
            CLKOS2_DIV => 12, CLKOS2_CPHASE => 11,
            CLKOS3_DIV => 25, CLKOS3_CPHASE => 24,
            PLLRST_ENA => "ENABLED", DPHASE_SOURCE => "ENABLED" )
        port map (
            CLKI => CLKI, CLKFB => fb, CLKINTFB => fb, RST => RST,
            PHASESEL1 => PHASESEL(1), PHASESEL0 => PHASESEL(0), PHASEDIR => PHASEDIR,
            PHASESTEP => PHASESTEP, PHASELOADREG => PHASELOADREG,
            STDBY => '0', PLLWAKESYNC => '0', ENCLKOP => '0',
            ENCLKOS => ENCLKOS, ENCLKOS2 => ENCLKOS2, ENCLKOS3 => ENCLKOS3,
            CLKOP => CLKOP, CLKOS => CLKOS, CLKOS2 => CLKOS2, CLKOS3 => CLKOS3,
            LOCK => LOCK, INTLOCK => open, REFCLK => open );
end architecture;

-- The last gate before a pin: "low" while use_low and PHI2 is low, else "high".
-- One LUT, so the raw edge of PHI2 cannot glitch it, and one per pin, so that
-- tools/place_pins.py can put each beside its pad. phi2_n comes from the pin.
library ieee;
use ieee.std_logic_1164.all;

entity pin_mux is
    generic ( g_invert : boolean := false );
    port (
        phi2_n, use_low, low, high : in  std_logic;
        q                          : out std_logic );
end entity;

architecture rtl of pin_mux is
    component LUT4
        generic ( INIT : std_logic_vector(15 downto 0) );
        port ( A, B, C, D : in std_logic; Z : out std_logic );
    end component;
begin
    r_plain: if not g_invert generate
        i_pin_lut: LUT4 generic map ( INIT => X"CAAA" )
            port map ( A => high, B => low, C => use_low, D => phi2_n, Z => q );
    end generate;
    r_inverted: if g_invert generate
        i_pin_lut: LUT4 generic map ( INIT => X"3555" )
            port map ( A => high, B => low, C => use_low, D => phi2_n, Z => q );
    end generate;
end architecture;

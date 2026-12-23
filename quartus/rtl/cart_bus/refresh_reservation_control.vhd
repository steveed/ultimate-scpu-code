library ieee;
use ieee.std_logic_1164.all;

-- Diagnostic control for separating the two C64 refresh reservations in one
-- fitted image. An E4-E7 debug-select write latches the disable bits; ordinary
-- firmware selector traffic cannot change them afterward.
entity refresh_reservation_control is
port (
    clock           : in  std_logic;
    reset           : in  std_logic;
    debug_select    : in  std_logic_vector(7 downto 0);
    rmw_reserve_in  : in  std_logic;
    read_reserve_in : in  std_logic;

    rmw_reserve_out  : out std_logic;
    read_reserve_out : out std_logic;
    mode             : out std_logic_vector(1 downto 0) );
end entity;

architecture rtl of refresh_reservation_control is
    -- bit 1 disables D011 RMW reservation; bit 0 disables read reservation.
    signal mode_i : std_logic_vector(1 downto 0) := "00";
begin
    process(clock)
    begin
        if rising_edge(clock) then
            if reset = '1' then
                mode_i <= "00";
            elsif debug_select(7 downto 2) = "111001" then -- E4-E7
                mode_i <= debug_select(1 downto 0);
            end if;
        end if;
    end process;

    rmw_reserve_out  <= rmw_reserve_in and not mode_i(1);
    read_reserve_out <= read_reserve_in and not mode_i(0);
    mode <= mode_i;
end architecture;

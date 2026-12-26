-- The Mac's way into the SuperCPU design, over the JTAG USER1 register.
--
-- Reading: as rtl/common/jtag_mailbox.vhd. A 64-bit scan returns 5CDB2A, the
-- address given in bits 39..32 of the scan before, and that word: 00-EF from
-- memory, F0-F7 live status.
-- Writing: a scan that leaves A5 in bits 63..56 delivers bits 55..48 (kind) and
-- 32..1 (data) to the firmware, one word at a time. Bit 0 cannot be used, as
-- JTAGG hands over TDI one clock late.
--
-- armed is needed before the design may touch the expansion port. Only a write
-- of the key below sets it, and any other write of that kind clears it.
--
-- host_reset asks for a reset of the C128. The same key with its own kind starts
-- it and a counter ends it, so a lost connection cannot leave the C128 in reset.
-- The firmware is not involved: this works whatever state that is in.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity jtag_port is
    generic ( g_reset_clocks : positive );
    port (
        clock      : in  std_logic;
        reset      : in  std_logic;
        we         : in  std_logic_vector(3 downto 0);
        address    : in  std_logic_vector(7 downto 0);
        wdata      : in  std_logic_vector(31 downto 0);
        status     : in  std_logic_vector(255 downto 0);
        rx_valid   : out std_logic;
        rx_overrun : out std_logic;
        rx_kind    : out std_logic_vector(7 downto 0);
        rx_data    : out std_logic_vector(31 downto 0);
        rx_taken   : in  std_logic;
        armed      : out std_logic;
        host_reset : out std_logic );
end entity;

architecture rtl of jtag_port is
    component JTAGG
        port (
            JTDO1, JTDO2 : in std_logic;
            JTDI, JTCK, JRTI1, JRTI2, JSHIFT, JUPDATE, JRSTN, JCE1, JCE2 : out std_logic );
    end component;

    constant c_arm_kind : std_logic_vector(7 downto 0)  := X"A7";
    constant c_reset_kind : std_logic_vector(7 downto 0) := X"A8";
    constant c_arm_key  : std_logic_vector(31 downto 0) := X"C128D21E";
    type t_lane is array (0 to 255) of std_logic_vector(7 downto 0);

    signal jtck, jshift, jce1, jtdi : std_logic;
    signal shift_n, ce_n, tdi_n     : std_logic := '0';
    signal shifting                 : std_logic := '0';
    signal shreg    : std_logic_vector(63 downto 0) := (others => '0');
    signal addr_j   : unsigned(7 downto 0) := (others => '0');
    signal addr_q   : unsigned(7 downto 0) := (others => '0');
    signal ram_q    : std_logic_vector(31 downto 0);
    signal status_q : std_logic_vector(31 downto 0) := (others => '0');
    signal data_q   : std_logic_vector(31 downto 0) := (others => '0');

    signal word_j   : std_logic_vector(39 downto 0) := (others => '0');
    signal toggle_j : std_logic := '0';
    signal toggle_s : std_logic_vector(2 downto 0) := "000";
    signal valid_i  : std_logic := '0';
    signal reset_i    : std_logic := '0';
    signal reset_left : natural range 0 to g_reset_clocks := 0;
begin
    i_jtag: JTAGG
        port map (
            JTDO1 => shreg(0), JTDO2 => '0', JTDI => jtdi, JTCK => jtck,
            JRTI1 => open, JRTI2 => open, JSHIFT => jshift, JUPDATE => open,
            JRSTN => open, JCE1 => jce1, JCE2 => open );

    r_lane: for i in 0 to 3 generate
        signal ram : t_lane := (others => (others => '0'));
    begin
        process(clock)
        begin
            if rising_edge(clock) then
                if we(i) = '1' then
                    ram(to_integer(unsigned(address))) <= wdata(8*i + 7 downto 8*i);
                end if;
            end if;
        end process;
        ram_q(8*i + 7 downto 8*i) <= ram(to_integer(addr_j)) when rising_edge(jtck);
    end generate;

    process(jtck)
    begin
        if falling_edge(jtck) then
            shift_n <= jshift;
            ce_n    <= jce1;
            tdi_n   <= jtdi;
        end if;
    end process;

    process(jtck)
    begin
        if rising_edge(jtck) then
            addr_j   <= unsigned(shreg(39 downto 32));
            addr_q   <= addr_j;
            status_q <= status(32*to_integer(addr_j(2 downto 0)) + 31 downto
                               32*to_integer(addr_j(2 downto 0)));
            if addr_q(7 downto 3) = "11110" then
                data_q <= status_q;
            else
                data_q <= ram_q;
            end if;
            shifting <= ce_n and shift_n;
            if ce_n = '1' then
                if shift_n = '1' then
                    shreg <= tdi_n & shreg(63 downto 1);
                else
                    shreg <= X"5CDB2A" & std_logic_vector(addr_q) & data_q;
                end if;
            elsif shifting = '1' and shreg(63 downto 56) = X"A5" then
                word_j   <= shreg(55 downto 48) & shreg(32 downto 1);
                toggle_j <= not toggle_j;
            end if;
        end if;
    end process;

    rx_valid   <= valid_i;
    host_reset <= reset_i;
    process(clock)
    begin
        if rising_edge(clock) then
            toggle_s <= toggle_s(1 downto 0) & toggle_j;
            if rx_taken = '1' then
                valid_i <= '0';
            end if;
            if reset_left = 0 then
                reset_i <= '0';
            else
                reset_left <= reset_left - 1;
            end if;
            if toggle_s(2) /= toggle_s(1) then      -- word_j has been stable since
                rx_kind <= word_j(39 downto 32);
                rx_data <= word_j(31 downto 0);
                if word_j(39 downto 32) = c_arm_kind then
                    armed <= '0';
                    if word_j(31 downto 0) = c_arm_key then
                        armed <= '1';
                    end if;
                elsif word_j(39 downto 32) = c_reset_kind then
                    if word_j(31 downto 0) = c_arm_key and reset_i = '0' then
                        reset_i    <= '1';
                        reset_left <= g_reset_clocks;
                    end if;
                else
                    valid_i <= '1';
                    if valid_i = '1' and rx_taken = '0' then
                        rx_overrun <= '1';
                    end if;
                end if;
            end if;
            if reset = '1' then
                valid_i    <= '0';
                rx_overrun <= '0';
                armed      <= '0';
                reset_i    <= '0';
                reset_left <= 0;
            end if;
        end if;
    end process;
end architecture;

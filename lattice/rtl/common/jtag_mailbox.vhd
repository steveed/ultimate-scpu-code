-- 256 x 32-bit mailbox: written by the CPU, read over JTAG (user register ER1).
--
-- Each 64-bit scan returns, LSB first: data(32), address(8), X"5CDB2A". Bits
-- 31..38 of the word shifted in choose the address the next scan returns (one
-- lower than where they land, because JTAGG delivers TDI a clock late).
-- Addresses F0..F3 return the live `status` words instead of memory, so there is
-- something to read even when the CPU never starts.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity jtag_mailbox is
    port (
        clock   : in  std_logic;
        we      : in  std_logic_vector(3 downto 0);
        address : in  unsigned(7 downto 0);
        wdata   : in  std_logic_vector(7 downto 0);
        status  : in  std_logic_vector(127 downto 0) );
end entity;

architecture rtl of jtag_mailbox is
    component JTAGG
        port (
            JTDO1, JTDO2 : in std_logic;
            JTDI, JTCK, JRTI1, JRTI2, JSHIFT, JUPDATE, JRSTN, JCE1, JCE2 : out std_logic );
    end component;

    type t_lane is array (0 to 255) of std_logic_vector(7 downto 0);

    signal jtck, jshift, jce1, jtdi : std_logic;
    signal shift_n, ce_n, tdi_n     : std_logic := '0';
    signal shreg    : std_logic_vector(63 downto 0) := (others => '0');
    signal addr_j   : unsigned(7 downto 0) := (others => '0');
    signal addr_q   : unsigned(7 downto 0) := (others => '0');
    signal ram_q    : std_logic_vector(31 downto 0);
    signal status_q : std_logic_vector(31 downto 0) := (others => '0');
    signal data_q   : std_logic_vector(31 downto 0) := (others => '0');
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
                    ram(to_integer(address)) <= wdata;
                end if;
            end if;
        end process;
        ram_q(8*i + 7 downto 8*i) <= ram(to_integer(addr_j)) when rising_edge(jtck);
    end generate;

    -- JTAGG changes these right after the rising edge of JTCK; retime them on
    -- the falling edge (see probe/u2pl_probe_top.vhd).
    process(jtck)
    begin
        if falling_edge(jtck) then
            shift_n <= jshift;
            ce_n    <= jce1;
            tdi_n   <= jtdi;
        end if;
    end process;

    -- The address sits in shreg from the end of one scan until the next capture;
    -- the lookup needs three clocks, so idle a few between scans.
    process(jtck)
    begin
        if rising_edge(jtck) then
            addr_j   <= unsigned(shreg(39 downto 32));
            addr_q   <= addr_j;
            status_q <= status(32*to_integer(addr_j(1 downto 0)) + 31 downto
                               32*to_integer(addr_j(1 downto 0)));
            if addr_q(7 downto 2) = "111100" then
                data_q <= status_q;
            else
                data_q <= ram_q;
            end if;
            if ce_n = '1' then
                if shift_n = '1' then
                    shreg <= tdi_n & shreg(63 downto 1);
                else
                    shreg <= X"5CDB2A" & std_logic_vector(addr_q) & data_q;
                end if;
            end if;
        end if;
    end process;
end architecture;

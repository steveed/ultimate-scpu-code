-- Passive bring-up probe for the Ultimate II+L.
--
-- Never drives the expansion port: every bus signal is an input here, the
-- slot buffers stay disabled and the host reset transistor stays off. It
-- blinks LED_CARTn and measures the host clocks, readable over JTAG (ER1).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity u2pl_probe_top is
    generic (
        g_window : natural := 50_000_000 );  -- RMII_REFCLK cycles: one second
    port (
        RMII_REFCLK    : in  std_logic;
        CLOCK_50       : in  std_logic;

        SLOT_PHI2      : in  std_logic;  -- inverted on the board (74LV14)
        SLOT_DOTCLK    : in  std_logic;
        SLOT_RSTn      : in  std_logic;
        SLOT_BA        : in  std_logic;
        SLOT_DMAn      : in  std_logic;
        SLOT_RWn       : in  std_logic;
        SLOT_IRQn      : in  std_logic;
        SLOT_NMIn      : in  std_logic;
        SLOT_EXROMn    : in  std_logic;
        SLOT_GAMEn     : in  std_logic;
        SLOT_ROMHn     : in  std_logic;
        SLOT_ROMLn     : in  std_logic;
        SLOT_IO1n      : in  std_logic;
        SLOT_IO2n      : in  std_logic;
        SLOT_VCC       : in  std_logic;
        SLOT_ADDR      : in  std_logic_vector(15 downto 0);
        SLOT_DATA      : in  std_logic_vector(7 downto 0);
        CAS_MOTOR      : in  std_logic;
        CAS_SENSE      : in  std_logic;
        CAS_READ       : in  std_logic;
        CAS_WRITE      : in  std_logic;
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
        SDRAM_CKE      : out std_logic;
        FLASH_CSn      : out std_logic;
        LED_DISKn      : out std_logic;
        LED_CARTn      : out std_logic;
        LED_SDACTn     : out std_logic;
        LED_MOTORn     : out std_logic );
end entity;

architecture rtl of u2pl_probe_top is
    component OSCG
        generic ( DIV : integer := 128 );
        port ( OSC : out std_logic );
    end component;

    component JTAGG
        port (
            JTDO1, JTDO2 : in std_logic;
            JTDI, JTCK, JRTI1, JRTI2, JSHIFT, JUPDATE, JRSTN, JCE1, JCE2 : out std_logic );
    end component;

    constant c_magic : std_logic_vector(31 downto 0) := X"5C128B01";

    signal osc      : std_logic;
    signal osc_cnt  : unsigned(31 downto 0) := (others => '0');
    signal c50_div  : unsigned(3 downto 0) := (others => '0');

    signal phi2_s, dot_s, c50_s, osc_s : std_logic_vector(2 downto 0) := (others => '0');
    signal win_cnt  : natural range 0 to g_window - 1 := 0;
    signal phi2_n, phi2_lo, dot_n, c50_n, osc_n : unsigned(31 downto 0) := (others => '0');
    signal per, per_max : unsigned(15 downto 0) := (others => '0');
    signal per_min  : unsigned(15 downto 0) := (others => '1');
    signal r_phi2, r_phi2_lo, r_dot, r_c50, r_osc : unsigned(31 downto 0) := (others => '0');
    signal r_min, r_max : unsigned(15 downto 0) := (others => '0');
    signal seq      : unsigned(7 downto 0) := (others => '0');

    signal pins     : std_logic_vector(23 downto 0);
    signal status   : std_logic_vector(287 downto 0);
    signal shreg    : std_logic_vector(287 downto 0) := (others => '0');
    signal jtck, jshift, jce1, jtdi : std_logic;
    signal shift_n, ce_n, tdi_n     : std_logic := '0';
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
    SDRAM_CKE      <= '0';
    FLASH_CSn      <= '1';
    LED_DISKn      <= '1';
    LED_SDACTn     <= '1';
    LED_MOTORn     <= '1';

    -- The internal oscillator (about 2.4 MHz) keeps the LED blinking even if
    -- the board's reference clock is missing.
    i_osc: OSCG generic map ( DIV => 128 ) port map ( OSC => osc );
    osc_cnt   <= osc_cnt + 1 when rising_edge(osc);
    LED_CARTn <= osc_cnt(19);

    c50_div <= c50_div + 1 when rising_edge(CLOCK_50);

    process(RMII_REFCLK)
    begin
        if rising_edge(RMII_REFCLK) then
            phi2_s <= phi2_s(1 downto 0) & SLOT_PHI2;
            dot_s  <= dot_s(1 downto 0) & SLOT_DOTCLK;
            c50_s  <= c50_s(1 downto 0) & c50_div(3);
            osc_s  <= osc_s(1 downto 0) & osc;

            if phi2_s(1) = '0' then
                phi2_lo <= phi2_lo + 1;
            end if;
            if dot_s(2 downto 1) = "01" then dot_n <= dot_n + 1; end if;
            if c50_s(2 downto 1) = "01" then c50_n <= c50_n + 1; end if;
            if osc_s(2 downto 1) = "01" then osc_n <= osc_n + 1; end if;

            if per /= X"FFFF" then
                per <= per + 1;
            end if;
            if phi2_s(2 downto 1) = "01" then
                phi2_n <= phi2_n + 1;
                per    <= X"0001";
                -- The first edge of a window closes a period begun in the last.
                if phi2_n /= 0 then
                    if per < per_min then per_min <= per; end if;
                    if per > per_max then per_max <= per; end if;
                end if;
            end if;

            if win_cnt = g_window - 1 then
                win_cnt   <= 0;
                seq       <= seq + 1;
                r_phi2    <= phi2_n;   phi2_n  <= (others => '0');
                r_phi2_lo <= phi2_lo;  phi2_lo <= (others => '0');
                r_dot     <= dot_n;    dot_n   <= (others => '0');
                r_c50     <= c50_n;    c50_n   <= (others => '0');
                r_osc     <= osc_n;    osc_n   <= (others => '0');
                r_min     <= per_min;  per_min <= (others => '1');
                r_max     <= per_max;  per_max <= (others => '0');
            else
                win_cnt <= win_cnt + 1;
            end if;
        end if;
    end process;

    pins <= '0' & BOARD_REVn & BUTTON & SLOT_VCC & SLOT_RSTn & SLOT_BA & SLOT_DMAn &
            SLOT_RWn & SLOT_IRQn & SLOT_NMIn & SLOT_EXROMn & SLOT_GAMEn &
            SLOT_ROMHn & SLOT_ROMLn & SLOT_IO1n & SLOT_IO2n & CAS_MOTOR & CAS_SENSE;

    -- LSB first on the wire: magic, then the fields in this order.
    status <= std_logic_vector(osc_cnt) & std_logic_vector(seq) & pins &
              std_logic_vector(r_max) & std_logic_vector(r_min) &
              std_logic_vector(r_osc) & std_logic_vector(r_c50) &
              std_logic_vector(r_dot) & std_logic_vector(r_phi2_lo) &
              std_logic_vector(r_phi2) & c_magic;

    i_jtag: JTAGG
        port map (
            JTDO1 => shreg(0), JTDO2 => '0', JTDI => jtdi, JTCK => jtck,
            JRTI1 => open, JRTI2 => open, JSHIFT => jshift, JUPDATE => open,
            JRSTN => open, JCE1 => jce1, JCE2 => open );

    -- JTAGG changes these right after the rising edge of JTCK, which races the
    -- global clock: far registers shifted when they should have loaded. Retime
    -- them on the falling edge for half a cycle of margin either way.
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
            if ce_n = '1' then
                if shift_n = '1' then
                    shreg <= tdi_n & shreg(shreg'high downto 1);
                else
                    shreg <= status;
                end if;
            end if;
        end if;
    end process;
end architecture;

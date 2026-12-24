-- Records what the expansion-port pins do and hands it over through JTAG (ER1).
-- Has no outputs to the bus; `buffer_en` only connects the pins, and is off
-- until the host asks for it.
--
-- A 64-bit scan returns, LSB first: data(36), address(13), "101110001011010".
-- The word shifted in lands one bit higher than sent (JTAGG delivers TDI late).
-- As landed: 63..48 = C0DE marks a valid command, 44..32 = address the next scan
-- returns, 1 = buffer enable, 2 = mode, 3 = toggle to start a capture.
--
-- Mode 0 stores a sample every clock; mode 1 stores one per PHI2 edge, taken
-- 20 ns before the last sample that precedes the edge.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity bus_listener is
    generic (
        g_window : natural := 100_000_000;      -- clocks per frequency count
        g_depth  : natural := 12 );             -- log2 of the samples stored
    port (
        clock     : in  std_logic;
        pins      : in  std_logic_vector(35 downto 0);  -- 24 PHI2, 25 DOTCLK
        extra     : in  std_logic_vector(35 downto 0);  -- live status only
        buffer_en : out std_logic );
end entity;

architecture rtl of bus_listener is
    component JTAGG
        port (
            JTDO1, JTDO2 : in std_logic;
            JTDI, JTCK, JRTI1, JRTI2, JSHIFT, JUPDATE, JRSTN, JCE1, JCE2 : out std_logic );
    end component;

    subtype t_word is std_logic_vector(35 downto 0);
    type t_ram is array (0 to 2**g_depth - 1) of t_word;
    type t_hist is array (0 to 3) of t_word;
    type t_status is array (0 to 7) of t_word;

    signal ram      : t_ram;
    signal meta     : t_word := (others => '0');
    signal h        : t_hist := (others => (others => '0'));
    signal low, high : t_word := (others => '0');
    signal we       : std_logic := '0';
    signal waddr    : unsigned(g_depth - 1 downto 0) := (others => '0');
    signal wdata    : t_word := (others => '0');
    signal wptr     : unsigned(g_depth - 1 downto 0) := (others => '0');
    signal running  : std_logic := '0';
    signal done     : std_logic := '0';
    signal ctrl_1, ctrl_2 : std_logic_vector(3 downto 1) := (others => '0');
    signal arm_d    : std_logic := '0';
    signal window   : natural range 0 to g_window - 1 := 0;
    signal phi_n, dot_n, phi_r, dot_r : unsigned(27 downto 0) := (others => '0');
    signal seconds  : unsigned(15 downto 0) := (others => '0');
    signal status   : t_status;

    signal jtck, jshift, jce1, jtdi : std_logic;
    signal shift_n, ce_n, tdi_n     : std_logic := '0';
    signal shreg    : std_logic_vector(63 downto 0) := (others => '0');
    signal ctrl     : std_logic_vector(3 downto 1) := (others => '0');
    signal addr, addr_q : unsigned(12 downto 0) := (others => '0');
    signal ram_q, status_q, data_q : t_word := (others => '0');
begin
    buffer_en <= ctrl_2(1);

    process(clock)
        variable store : boolean;
    begin
        if rising_edge(clock) then
            meta   <= pins;
            h      <= meta & h(0 to 2);
            ctrl_1 <= ctrl;
            ctrl_2 <= ctrl_1;
            arm_d  <= ctrl_2(3);

            if h(0)(24) = '1' and h(1)(24) = '0' then phi_n <= phi_n + 1; end if;
            if h(0)(25) = '1' and h(1)(25) = '0' then dot_n <= dot_n + 1; end if;
            if window = g_window - 1 then
                window  <= 0;
                seconds <= seconds + 1;
                phi_r   <= phi_n;  phi_n <= (others => '0');
                dot_r   <= dot_n;  dot_n <= (others => '0');
            else
                window <= window + 1;
            end if;

            low  <= low or not h(0);
            high <= high or h(0);

            store := running = '1' and (ctrl_2(2) = '0' or h(0)(24) /= h(1)(24));
            we    <= '0';
            waddr <= wptr;
            if ctrl_2(2) = '0' then
                wdata <= h(0);
            else
                wdata <= h(3);
            end if;
            if store then
                we   <= '1';
                wptr <= wptr + 1;
                if wptr = 2**g_depth - 1 then
                    running <= '0';
                    done    <= '1';
                end if;
            end if;

            if ctrl_2(3) /= arm_d then
                running <= '1';
                done    <= '0';
                wptr    <= (others => '0');
                low     <= (others => '0');
                high    <= (others => '0');
            end if;
        end if;
    end process;

    -- Kept apart from the logic so it becomes block RAM.
    process(clock)
    begin
        if rising_edge(clock) then
            if we = '1' then
                ram(to_integer(waddr)) <= wdata;
            end if;
        end if;
    end process;

    process(jtck)
    begin
        if rising_edge(jtck) then
            ram_q <= ram(to_integer(addr(g_depth - 1 downto 0)));
        end if;
    end process;

    -- Sampled asynchronously; the host only trusts them once they are stable.
    status(0) <= X"115" & std_logic_vector(seconds) & "000" & done & running & ctrl_2;
    status(1) <= low;
    status(2) <= high;
    status(3) <= X"00" & std_logic_vector(phi_r);
    status(4) <= X"00" & std_logic_vector(dot_r);
    status(5) <= h(0);
    status(6) <= extra;
    status(7) <= (others => '0');

    i_jtag: JTAGG
        port map (
            JTDO1 => shreg(0), JTDO2 => '0', JTDI => jtdi, JTCK => jtck,
            JRTI1 => open, JRTI2 => open, JSHIFT => jshift, JUPDATE => open,
            JRSTN => open, JCE1 => jce1, JCE2 => open );

    -- Retimed on the falling edge; see probe/u2pl_probe_top.vhd.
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
            -- A command is complete once the scan has ended. The mark is wiped
            -- by the next capture, so each one is taken once. Host idles a few
            -- clocks between scans for the lookup.
            if ce_n = '0' and shreg(63 downto 48) = X"C0DE" then
                addr <= unsigned(shreg(44 downto 32));
                ctrl <= shreg(3 downto 1);
            end if;
            addr_q   <= addr;
            status_q <= status(to_integer(addr(2 downto 0)));
            if addr_q(12) = '1' then
                data_q <= status_q;
            else
                data_q <= ram_q;
            end if;
            if ce_n = '1' then
                if shift_n = '1' then
                    shreg <= tdi_n & shreg(63 downto 1);
                else
                    shreg <= "101110001011010" & std_logic_vector(addr_q) & data_q;
                end if;
            end if;
        end if;
    end process;
end architecture;

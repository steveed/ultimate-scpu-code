-- Feeds bus_listener a made-up bus and reads it back through the JTAG model.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.tb_jtag.all;

entity tb_listen is
end entity;

architecture tb of tb_listen is
    signal clock, phi, dot, buffer_en : std_logic := '0';
    signal stop  : boolean := false;
    signal cycle : unsigned(15 downto 0) := (others => '0');
    signal pins  : std_logic_vector(35 downto 0);
begin
    clock <= not clock after 5 ns when not stop;
    phi   <= not phi after 490 ns when not stop;
    dot   <= not dot after 61 ns when not stop;
    cycle <= cycle + 1 when phi'event;
    -- Address changes with every half cycle; data is its low byte inverted.
    pins  <= X"FF" & "11" & dot & phi & not std_logic_vector(cycle(7 downto 0)) & std_logic_vector(cycle);

    dut: entity work.bus_listener
        generic map ( g_window => 9800, g_depth => 6 )
        port map ( clock => clock, pins => pins, extra => X"123456789", buffer_en => buffer_en );

    process
        variable got  : std_logic_vector(63 downto 0);
        variable d, prev : std_logic_vector(35 downto 0);

        procedure tick(s, c, x : std_logic) is
        begin
            wait for 100 ns;  tck <= '1';
            wait for 1 ns;    shift <= s;  ce <= c;  tdi <= x;
            wait for 99 ns;   tck <= '0';
        end procedure;

        procedure scan(address : natural; ctrl : std_logic_vector(3 downto 1)) is
            variable w, send : std_logic_vector(63 downto 0);
        begin
            w := X"C0DE" & "000" & std_logic_vector(to_unsigned(address, 13)) & X"0000000" & ctrl & '0';
            send := '0' & w(63 downto 1);
            tick('0', '1', '0');
            for i in 0 to 63 loop
                tick('1', '1', send(i));
                wait for 0 ns;
                got(i) := tdo;
            end loop;
            for i in 0 to 7 loop tick('0', '0', '0'); end loop;
        end procedure;

        procedure fetch(address : natural; ctrl : std_logic_vector(3 downto 1)) is
        begin
            scan(address, ctrl);
            scan(address, ctrl);
            assert got(63 downto 36) = "101110001011010" & std_logic_vector(to_unsigned(address, 13))
                report "frame " & to_hstring(got) severity failure;
            d := got(35 downto 0);
        end procedure;
    begin
        for i in 0 to 9 loop tick('0', '0', '0'); end loop;
        assert buffer_en = '0' report "buffers on at power-up" severity failure;
        fetch(4096, "000");
        assert buffer_en = '0' and d(35 downto 24) = X"115" severity failure;
        fetch(4096 + 6, "001");
        assert buffer_en = '1' and d = X"123456789" report "enable" severity failure;
        wait for 200 us;                        -- two whole counting windows
        fetch(4096 + 3, "001");
        assert unsigned(d) = 100 report "PHI2 count " & to_hstring(d) severity failure;

        scan(4096, "111");                      -- one record per PHI2 edge
        wait for 40 us;
        fetch(4096, "111");
        assert d(4 downto 3) = "10" report "capture not done" severity failure;
        for i in 0 to 63 loop
            fetch(i, "111");
            assert d(23 downto 16) = not d(7 downto 0) report "torn record" severity failure;
            if i > 0 then
                assert unsigned(d(15 downto 0)) = unsigned(prev(15 downto 0)) + 1
                    and d(24) /= prev(24) report "missed an edge" severity failure;
            end if;
            prev := d;
        end loop;

        scan(4096, "001");                      -- one record per clock
        wait for 2 us;
        fetch(4096, "001");
        assert d(4 downto 3) = "10" report "capture not done" severity failure;
        fetch(0, "001");
        prev := d;
        fetch(63, "001");
        assert unsigned(d(15 downto 0)) - unsigned(prev(15 downto 0)) <= 1 severity failure;

        scan(4096, "000");
        for i in 0 to 9 loop tick('0', '0', '0'); end loop;
        assert buffer_en = '0' report "buffers stayed on" severity failure;
        report "PASS";
        stop <= true;
        wait;
    end process;
end architecture;

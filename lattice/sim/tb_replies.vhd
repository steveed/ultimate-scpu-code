-- Replies from the DDR2 on their way to the 50 MHz side, with what went wrong on
-- the board done on purpose: clocks that are not quite in phase, and DATAVALID
-- pulses that go missing. Every read must be answered, with its own data.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mem_bus_pkg.all;

entity tb_replies is
    generic ( g_skew_ps : integer := 0;         -- of clock_1x against clock_2x
              g_drop    : natural := 0;         -- lose every n-th DATAVALID
              g_odd     : natural := 0 );       -- 1: answer on the other half of clock_1x
end entity;

architecture tb of tb_replies is
    constant c_reads : natural := 400;
    signal base_1x, base_2x, clock_1x, clock_2x, reset : std_logic := '1';
    signal done      : boolean := false;
    signal req, req_2x   : t_mem_req_32 := c_mem_req_32_init;
    signal resp, resp_2x : t_mem_resp_32 := c_mem_resp_32_init;
    signal align, phase : std_logic := '0';
    signal skew      : time := 0 ns;    -- applied once the adapter is aligned
    signal valid, due, sent : std_logic := '0';
    signal diag      : std_logic_vector(12 downto 0);
    signal pipe      : std_logic_vector(0 to 9) := (others => '0');
    type t_data is array (0 to 10) of std_logic_vector(31 downto 0);
    signal data      : t_data;
begin
    process
    begin
        while not done loop
            base_1x <= '1'; base_2x <= '1'; wait for 5 ns;
            base_2x <= '0'; wait for 5 ns;
            base_1x <= '0'; base_2x <= '1'; wait for 5 ns;
            base_2x <= '0'; wait for 5 ns;
        end loop;
        wait;
    end process;
    clock_2x <= transport base_2x after 3 ns;
    clock_1x <= transport base_1x after 3 ns + skew;
    reset    <= '0' after 200 ns;

    i_adapter: entity work.memreq_halfrate2
        port map ( clock_1x => clock_1x, clock_2x => clock_2x, reset_1x => reset, toggle_r_2x => align, phase_out => phase, mem_req_1x => req,
                   mem_resp_1x => resp, inhibit_2x => open, mem_req_2x => req_2x, mem_resp_2x => resp_2x );
    i_watch: entity work.read_watch
        port map ( clock => clock_2x, reset => reset, sent => sent, valid => valid, reply_due => due, diag => diag );

    -- A memory with a fixed latency. Outputs settle 300 ps after the clock, as
    -- the fastest registers on the chip do.
    resp_2x.rack     <= req_2x.request;
    resp_2x.rack_tag <= req_2x.tag when req_2x.request = '1' else X"00";
    process(clock_2x)
        variable n, answered : natural := 0;
    begin
        if rising_edge(clock_2x) then
            sent <= req_2x.request and not reset after 300 ps;
            pipe <= (req_2x.request and not reset) & pipe(0 to 8) after 300 ps;
            data <= (std_logic_vector(resize(req_2x.address, 32))) & data(0 to 9) after 300 ps;
            valid <= '0' after 300 ps;
            if pipe(7 + g_odd) = '1' then
                n := n + 1;
                if g_drop = 0 or n < 60 or n mod g_drop /= 0 then
                    valid <= '1' after 300 ps;
                end if;
            end if;
            resp_2x.dack_tag <= X"00" after 300 ps;
            if due = '1' then
                resp_2x.dack_tag <= X"5C" after 300 ps;
            end if;
            resp_2x.data <= data(8 + g_odd) after 300 ps;
        end if;
    end process;

    process
        variable waited : natural;
    begin
        wait until reset = '0';
        for try in 1 to 9 loop          -- as the firmware does
            assert try < 9 report "adapter cannot be aligned" severity failure;
            for k in 1 to try loop wait until rising_edge(clock_2x); end loop;
            align <= '1' after 300 ps, '0' after 10300 ps;
            for k in 1 to 10 loop wait until rising_edge(clock_1x); end loop;
            wait for 1 ns;
            exit when phase = '1';
        end loop;
        wait until rising_edge(base_2x);
        wait for 4 ns;
        skew <= g_skew_ps * 1 ps;
        for k in 1 to 5 loop wait until rising_edge(clock_1x); end loop;
        for i in 1 to c_reads loop
            req.request <= '1' after 300 ps;  req.read_writen <= '1' after 300 ps;
            req.tag <= X"5C" after 300 ps;    req.address <= to_unsigned(i * 4, 26) after 300 ps;
            loop
                wait until rising_edge(clock_1x);
                exit when resp.rack = '1';
            end loop;
            req.request <= '0' after 300 ps;
            waited := 0;
            loop
                wait until rising_edge(clock_1x);
                exit when resp.dack_tag = X"5C";
                waited := waited + 1;
                assert waited < 50 report "read " & integer'image(i) & " was never answered" severity failure;
            end loop;
            assert unsigned(resp.data) = i * 4 report "wrong data in read " & integer'image(i) & ": " & to_hstring(resp.data) severity failure;
            for k in 1 to i mod 4 + (19 / i) * 20 loop wait until rising_edge(clock_1x); end loop;
        end loop;
        assert diag(12) = '1' report "latency not learnt" severity failure;
        assert (g_drop = 0) = (diag(7 downto 0) = X"00") and diag(9 downto 8) = "00"
            report "wrong diagnosis " & to_string(diag) severity failure;
        report "tb_replies PASS, skew " & integer'image(g_skew_ps) & " ps, odd " & integer'image(g_odd) & ", missing pulses " &
               integer'image(to_integer(unsigned(diag(7 downto 0))));
        done <= true;
        wait;
    end process;
end architecture;

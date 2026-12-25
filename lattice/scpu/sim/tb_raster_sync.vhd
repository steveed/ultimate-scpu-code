-- How many host cycles does the core take at 1 MHz? The whole design runs the
-- raster search of Metal Dust (see raster_fw.c and tests/src/mdsync64.asm)
-- against a model of an NTSC beam. A 6510 reads $D012 every 7 cycles while it
-- polls and checks again 64 cycles after a hit. One more, and on a line of 65
-- the check can never succeed.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mem_bus_pkg.all;
use work.io_bus_pkg.all;
use work.tb_jtag.all;

entity tb_raster_sync is
    generic ( g_phase_ns : natural := 0;        -- of PHI2 against the clock
              g_frames   : natural := 10 );     -- to give it
end entity;

architecture tb of tb_raster_sync is
    constant c_lines : natural := 18;
    signal clock, clock_2x, clock_4x : std_logic := '0';
    signal reset     : std_logic := '1';
    signal done      : boolean := false;
    signal phi2, ba  : std_logic := '1';
    signal phi2_n    : std_logic;
    signal addr_o, addr_t, addr : std_logic_vector(15 downto 0);
    signal data_o, data_t, data : std_logic_vector(7 downto 0);
    signal rwn_o, rwn_t, rwn, dman_o, dman_oe : std_logic;
    signal cycle     : natural := 0;            -- host cycles since the start
    signal line_now  : natural := 0;
    signal host_data : std_logic_vector(7 downto 0) := X"FF";
    signal mem_req   : t_mem_req_32;
    signal mem_resp  : t_mem_resp_32 := c_mem_resp_32_init;
    signal ddr_req   : t_io_req;
    signal ddr_resp  : t_io_resp := c_io_resp_init;
begin
    process
    begin
        while not done loop
            for i in 0 to 3 loop
                clock_4x <= '1';
                if i mod 2 = 0 then clock_2x <= '1'; else clock_2x <= '0'; end if;
                if i < 2 then clock <= '1'; else clock <= '0'; end if;
                wait for 2500 ps;
                clock_4x <= '0';
                wait for 2500 ps;
            end loop;
        end loop;
        wait;
    end process;
    reset <= '0' after 200 ns;

    -- 65 cycles a line. To save time a frame has only the lines 240 to 257, not
    -- all 263: like the real one, that is one cycle more than a multiple of 7,
    -- which the check's 64 cycles exactly undo. What moves the search along the
    -- line is the time that the VIC takes on bad lines; there is one here.
    process
    begin
        wait for g_phase_ns * 1 ns;
        while not done loop
            phi2 <= '0';
            cycle <= cycle + 1;
            line_now <= 240 + ((cycle + 1) / 65) mod c_lines;
            ba <= '1';
            if ((cycle + 1) / 65) mod c_lines = 3 and (cycle + 1) mod 65 >= 12 and (cycle + 1) mod 65 < 55 then
                ba <= '0';
            end if;
            wait for 489 ns;
            phi2 <= '1';
            wait for 489 ns;
        end loop;
        wait;
    end process;
    phi2_n <= not phi2;

    dut: entity work.scpu_system
        port map (
            clock => clock, clock_2x => clock_2x, clock_4x => clock_4x, reset => reset,
            phi2_n => phi2_n, ba => ba, rstn => '1', rwn_i => rwn, irqn => '1', nmin => '1',
            addr_i => addr, data_i => data, addr_o => addr_o, addr_t => addr_t,
            data_o => data_o, data_t => data_t, rwn_o => rwn_o, rwn_t => rwn_t,
            dman_o => dman_o, dman_oe => dman_oe, nmin_o => open, nmin_oe => open,
            game_t => open, exrom_low => open, buffer_en => open,
            mem_req => mem_req, mem_resp => mem_resp, ddr_io_req => ddr_req,
            ddr_io_resp => ddr_resp, ddr_idle => '1', button => "111", led => open, slow => open );
    ddr_resp.ack <= (ddr_req.read or ddr_req.write) when rising_edge(clock);

    rwn <= rwn_o when rwn_t = '0' else '1';
    process(all)
    begin
        for i in addr'range loop
            addr(i) <= addr_o(i) when addr_t(i) = '0' else '1';
        end loop;
        for i in data'range loop
            data(i) <= data_o(i) when data_t(i) = '0' else host_data(i);
        end loop;
    end process;
    -- The VIC answers in the CPU's half of the cycle.
    host_data <= transport std_logic_vector(to_unsigned(line_now mod 256, 8)) after 200 ns
                 when phi2 = '1' and addr = X"D012" and rwn = '1' else X"FF" after 20 ns;

    -- 64 MB, a page at a time.
    p_mem: process(clock)
        type t_page is array (0 to 16383) of std_logic_vector(31 downto 0);
        type t_page_ptr is access t_page;
        type t_pages is array (0 to 1023) of t_page_ptr;
        type t_tags is array (0 to 4) of std_logic_vector(7 downto 0);
        type t_data is array (0 to 4) of std_logic_vector(31 downto 0);
        variable mem  : t_pages;
        variable tags : t_tags := (others => X"00");
        variable q    : t_data;
        variable p, a : natural;
    begin
        if rising_edge(clock) then
            tags(1 to 4) := tags(0 to 3);  tags(0) := X"00";
            q(1 to 4)    := q(0 to 3);
            mem_resp.rack     <= '0';
            mem_resp.rack_tag <= X"00";
            if mem_req.request = '1' and mem_resp.rack = '0' then
                assert not is_x(std_logic_vector(mem_req.address)) report "undefined memory address" severity failure;
                p := to_integer(mem_req.address(25 downto 16));
                a := to_integer(mem_req.address(15 downto 2));
                if mem(p) = null then
                    mem(p) := new t_page'(others => X"DEADBEEF");
                end if;
                mem_resp.rack     <= '1';
                mem_resp.rack_tag <= mem_req.tag;
                if mem_req.read_writen = '1' then
                    tags(0) := mem_req.tag;
                    q(0)    := mem(p)(a);
                else
                    for i in 0 to 3 loop
                        if mem_req.byte_en(i) = '1' then
                            mem(p)(a)(8*i + 7 downto 8*i) := mem_req.data(8*i + 7 downto 8*i);
                        end if;
                    end loop;
                end if;
            end if;
            mem_resp.dack_tag <= tags(4);
            mem_resp.data     <= q(4);
        end if;
    end process;

    p_check: process
        variable last, first, delta, polls, odd, checks, wrong : natural := 0;
        variable hit, stolen : boolean := false;

        procedure tick(s, c, d : std_logic) is
        begin
            wait for 50 ns;  tck <= '1';
            wait for 1 ns;   shift <= s;  ce <= c;  tdi <= d;
            wait for 49 ns;  tck <= '0';
        end procedure;
        variable v : std_logic_vector(63 downto 0);
    begin
        wait for 2 us;
        v := (others => '0');
        v(63 downto 48) := X"A5A7";
        v(32 downto 1)  := X"C128D21E";
        v := '0' & v(63 downto 1);
        tick('0', '1', '0');
        for i in 0 to 63 loop tick('1', '1', v(i)); end loop;
        for i in 0 to 5 loop tick('0', '0', '0'); end loop;

        loop
            wait until falling_edge(phi2);          -- line_now is the next cycle's already
            stolen := stolen or ba = '0';
            if first = 0 then
                assert now < 10 ms report "the program never read $D012" severity failure;
            elsif cycle - first > g_frames * 65 * c_lines then
                exit;
            end if;
            if dman_oe = '1' and dman_o = '0' and addr_t = X"0000" and rwn = '1' and addr = X"D012" then
                if first = 0 then
                    first := cycle;
                    report "first read of $D012";
                else
                    delta := cycle - last;
                    if hit then             -- the read before found line $FE
                        checks := checks + 1;
                        if delta /= 64 then wrong := wrong + 1; end if;
                        report "check " & integer'image(delta) & " cycles after a hit in cycle " &
                               integer'image((last - 1) mod 65) & " of the line";
                        hit := false;
                    else
                        polls := polls + 1;
                        if delta /= 7 and not stolen then odd := odd + 1; end if;
                        if polls <= 8 then report "poll after " & integer'image(delta); end if;
                        hit := 240 + ((cycle - 1) / 65) mod c_lines = 254;
                    end if;
                end if;
                last := cycle;
                stolen := ba = '0';
            elsif rwn = '0' and addr = X"D020" and data_t = X"00" then
                report "polls " & integer'image(polls) & ", of which not 7 cycles after the last " &
                       integer'image(odd) & "; checks " & integer'image(checks) & ", not at 64 " & integer'image(wrong);
                assert wrong = 0 and odd = 0 report "not one host cycle for every cycle" severity failure;
                report "tb_raster_sync PASS, converged after " & integer'image((cycle - first) / (65 * c_lines)) & " frames";
                done <= true;
                wait;
            end if;
        end loop;
        report "polls " & integer'image(polls) & ", of which not 7 cycles after the last " &
               integer'image(odd) & "; checks " & integer'image(checks) & ", not at 64 " & integer'image(wrong);
        assert false report "never converged" severity failure;
    end process;
end architecture;

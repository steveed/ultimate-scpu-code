-- The whole SuperCPU design short of the DDR2 and pins, running its real
-- firmware next to a model of a C128: start-up, loading over JTAG, arming, and
-- the first steps of the takeover. Above all it checks that nothing is driven
-- on the expansion port without permission, nor against the C128.
--
-- The host is a RAM with bus timing, not a CPU. The one routine the firmware
-- runs on it here, machine detection, is answered as a C128 would.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mem_bus_pkg.all;
use work.io_bus_pkg.all;
use work.tb_jtag.all;

entity tb_scpu_system is
end entity;

architecture tb of tb_scpu_system is
    constant c_key  : std_logic_vector(31 downto 0) := X"C128D21E";
    signal clock, clock_2x, clock_4x : std_logic := '0';
    signal reset     : std_logic := '1';
    signal done      : boolean := false;
    signal permitted : boolean := false;            -- the bench has armed it
    signal phi2      : std_logic := '0';
    signal rstn      : std_logic := '1';
    signal host_reset, rstn_line : std_logic;

    signal phi2_n, rwn_t, game_t : std_logic;
    signal addr_t : std_logic_vector(15 downto 0);
    signal data_t : std_logic_vector(7 downto 0);
    signal addr_o, addr_oe : std_logic_vector(15 downto 0);
    signal data_o, data_oe : std_logic_vector(7 downto 0);
    signal rwn_o, rwn_oe, dman_o, dman_oe, nmin_o, nmin_oe : std_logic;
    signal game_low, exrom_low, buffer_en : std_logic;
    signal addr      : std_logic_vector(15 downto 0);
    signal data      : std_logic_vector(7 downto 0);
    signal rwn, dman, nmin : std_logic;
    signal host_addr : std_logic_vector(15 downto 0) := X"C000";
    signal host_data : std_logic_vector(7 downto 0) := X"FF";
    signal host_has_bus, host_drives_data : boolean := true;
    signal writes, reads, detections : natural := 0;
    signal setup_min, hold_min : time := 1 us;

    signal mem_req   : t_mem_req_32;
    signal mem_resp  : t_mem_resp_32 := c_mem_resp_32_init;
    signal ddr_req   : t_io_req;
    signal ddr_resp  : t_io_resp := c_io_resp_init;
begin
    -- In phase, as from the PLL.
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
    phi2  <= not phi2 after 489 ns when not done;
    reset <= '0' after 200 ns;

    phi2_n   <= not phi2;
    addr_oe  <= not addr_t;
    data_oe  <= not data_t;
    rwn_oe   <= not rwn_t;
    game_low <= not game_t;

    rstn_line <= rstn and not host_reset;
    dut: entity work.scpu_system
        generic map ( g_reset_clocks => 5000 )
        port map (
            clock => clock, clock_2x => clock_2x, clock_4x => clock_4x, reset => reset,
            phi2_n => phi2_n, ba => '1', rstn => rstn_line, rwn_i => rwn, irqn => '1', nmin => nmin,
            addr_i => addr, data_i => data, addr_o => addr_o, addr_t => addr_t,
            data_o => data_o, data_t => data_t, rwn_o => rwn_o, rwn_t => rwn_t,
            dman_o => dman_o, dman_oe => dman_oe, nmin_o => nmin_o, nmin_oe => nmin_oe,
            game_t => game_t, exrom_low => exrom_low, buffer_en => buffer_en, host_reset => host_reset,
            mem_req => mem_req, mem_resp => mem_resp, ddr_io_req => ddr_req,
            ddr_io_resp => ddr_resp, ddr_idle => '1', button => "111", led => open, slow => open );

    -- The expansion port, with its pull-ups.
    dman <= dman_o when dman_oe = '1' else '1';
    nmin <= nmin_o when nmin_oe = '1' else '1';
    rwn  <= rwn_o  when rwn_oe  = '1' else '1';
    process(all)
    begin
        for i in addr'range loop
            addr(i) <= addr_o(i) when addr_oe(i) = '1' else host_addr(i);
        end loop;
        for i in data'range loop
            data(i) <= data_o(i) when data_oe(i) = '1' else host_data(i) when host_drives_data else '1';
        end loop;
    end process;
    -- /DMA low at the start of the CPU's half gives that half to the cartridge.
    host_has_bus     <= dman = '1' when rising_edge(phi2);
    host_drives_data <= phi2 = '1' and rwn = '1';

    p_rules: process(all)
        variable any : boolean;
    begin
        any := (or addr_oe) = '1' or (or data_oe) = '1' or rwn_oe = '1' or dman_oe = '1' or
               nmin_oe = '1' or game_low = '1' or exrom_low = '1' or buffer_en = '1';
        if now > 0 ns then
            assert not any or permitted report "drives the port without permission" severity failure;
            assert not (is_x(addr_oe) or is_x(data_oe) or is_x(rwn_oe) or is_x(dman_oe) or
                        is_x(nmin_oe) or is_x(buffer_en) or is_x(game_low) or is_x(exrom_low))
                report "undefined enable" severity failure;
        end if;
    end process;
    -- Sampled away from the edges, where both sides are changing over.
    p_contention: process
    begin
        wait until rising_edge(phi2);
        wait for 150 ns;
        for i in 0 to 5 loop
            assert not (host_has_bus and ((or addr_oe) = '1' or rwn_oe = '1' or (or data_oe) = '1'))
                report "drives the bus while the 8502 has it" severity failure;
            assert not (rwn = '1' and (or data_oe) = '1') report "drives data in a read" severity failure;
            wait for 50 ns;
        end loop;
        wait until falling_edge(phi2);
        wait for 180 ns;                                -- 120 ns hold, 60 to notice the edge
        for i in 0 to 5 loop
            assert (or data_oe) = '0' report "drives data in the VIC's half" severity failure;
            wait for 50 ns;
        end loop;
    end process;

    p_host: process(phi2, nmin, data, addr)
        type t_ram is array (0 to 65535) of std_logic_vector(7 downto 0);
        variable ram     : t_ram := (others => X"00");
        variable changed, fell : time := 0 ns;
        variable writing : boolean := false;
        variable page    : natural;
        variable pending : boolean := false;
    begin
        if falling_edge(nmin) then
            pending := true;
        end if;
        if (data'event or addr'event) then
            changed := now;
            if writing then
                if now - fell < hold_min then hold_min <= now - fell; end if;
                writing := false;
            end if;
        end if;
        if rising_edge(phi2) then
            if host_has_bus then
                host_addr <= std_logic_vector(unsigned(host_addr) xor X"0001");
                if pending and detections = 0 then      -- the detection routine
                    pending := false;
                    page := to_integer(unsigned(ram(16#319#)));
                    assert ram(16#318#) = X"00" and (page = 16#1A# or page = 16#1B#) and
                           ram(256*page) = X"78" and ram(256*page + 1) = X"A9" and
                           ram(256*page + 66) = std_logic_vector(to_unsigned(page, 8))
                        report "host routine is damaged" severity failure;
                    for i in 1 to 3 loop
                        ram(16#1BF0# + i) := X"4C";
                    end loop;
                    ram(16#1BF0#) := X"5A";
                    detections <= detections + 1;
                end if;
            end if;
        end if;
        if falling_edge(phi2) and not host_has_bus then
            assert not is_x(addr) and not is_x(rwn) report "undefined address" severity failure;
            if rwn = '0' then
                assert (and data_oe) = '1' and not is_x(data) report "write without data" severity failure;
                ram(to_integer(unsigned(addr))) := data;
                writes <= writes + 1;
                if now - changed < setup_min then setup_min <= now - changed; end if;
                writing := true;  fell := now;
            elsif rwn_oe = '1' then
                reads <= reads + 1;
            end if;
        end if;
        if phi2 = '1' and not is_x(addr) then
            host_data <= transport ram(to_integer(unsigned(addr))) after 200 ns;
        end if;
    end process;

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

    -- DDR2 registers, as in memtest/sim/tb_memtest.vhd.
    p_ddr: process(clock)
        variable phase : natural := 16#7C#;   -- one step, to save time
        variable rdsel : natural := 0;
        variable valid : natural := 0;
        variable down  : boolean := false;
        variable good  : boolean;
    begin
        if rising_edge(clock) then
            ddr_resp <= c_io_resp_init;
            ddr_resp.ack <= ddr_req.read or ddr_req.write;
            good := rdsel >= 10 and rdsel <= 12;
            if ddr_req.write = '1' then
                case ddr_req.address(3 downto 0) is
                    when X"2" => if unsigned(ddr_req.data) = 5 and good then valid := (valid + 2) mod 256; end if;
                    when X"4" => down := ddr_req.data(2) = '1';
                    when X"5" => if down then phase := phase - 4; else phase := phase + 4; end if;
                    when X"7" => valid := 0;
                    when X"8" => rdsel := to_integer(unsigned(ddr_req.data));
                    when others => null;
                end case;
            elsif ddr_req.read = '1' then
                case ddr_req.address(3 downto 0) is
                    when X"3" | X"E" => ddr_resp.data <= X"01";
                    when X"5" => ddr_resp.data <= std_logic_vector(to_unsigned(phase, 8));
                    when X"7" => ddr_resp.data <= std_logic_vector(to_unsigned(valid, 8));
                    when X"D" => if good then ddr_resp.data <= X"01"; end if;
                    when others => null;
                end case;
            end if;
        end if;
    end process;

    p_check: process
        type t_words is array (0 to 255) of unsigned(31 downto 0);
        variable w    : t_words := (others => (others => '0'));
        variable got, send : std_logic_vector(63 downto 0);
        variable t0 : time;
        variable sum  : unsigned(31 downto 0) := (others => '0');
        variable word : unsigned(31 downto 0);
        variable text : string(1 to 24) := (others => ' ');
        variable n    : natural;

        procedure tick(s, c, d : std_logic) is
        begin
            wait for 50 ns;  tck <= '1';
            wait for 1 ns;   shift <= s;  ce <= c;  tdi <= d;
            wait for 49 ns;  tck <= '0';
        end procedure;

        procedure scan is
        begin
            tick('0', '1', '0');
            for i in 0 to 63 loop
                tick('1', '1', send(i));
                wait for 0 ns;
                got(i) := tdo;
            end loop;
            for i in 0 to 5 loop
                tick('0', '0', '0');
            end loop;
        end procedure;

        procedure fetch(a : natural) is
        begin
            send := (others => '0');
            send(38 downto 31) := std_logic_vector(to_unsigned(a, 8));
            scan;  scan;
            assert got(63 downto 40) = X"5CDB2A" and unsigned(got(39 downto 32)) = a
                report "mailbox frame " & to_hstring(got) severity failure;
            w(a) := unsigned(got(31 downto 0));
        end procedure;

        -- The value to appear is shifted down one, for JTAGG's late TDI.
        procedure put(kind : std_logic_vector(7 downto 0); value : std_logic_vector(31 downto 0)) is
            variable v : std_logic_vector(63 downto 0);
        begin
            v    := X"A5" & kind & X"0000" & value;
            v(47 downto 33) := (others => '0');
            v(32 downto 1)  := value;
            v(0) := '0';
            send := '0' & v(63 downto 1);
            scan;
        end procedure;

        procedure wait_for(a : natural; value : natural; limit : time; what : string) is
            variable t : time := now;
        begin
            loop
                fetch(a);
                exit when w(a) = value;
                assert now - t < limit report "timeout: " & what severity failure;
                wait for 50 us;
            end loop;
        end procedure;
    begin
        wait for 1 us;
        wait_for(1, 4, 200 ms, "start-up");
        fetch(0);  fetch(3);
        assert w(0) = X"5C128C01" and w(3) = X"0000010B" report "start-up" severity failure;
        report "waiting for the ROM at " & time'image(now);

        -- A few words into the ROM image's place, and read back.
        put(X"10", X"00F00000");
        for i in 0 to 63 loop
            word := to_unsigned(i, 32) + (to_unsigned(255 - i, 32) sll 24) + X"00A50000";
            put(X"11", std_logic_vector(word));
            sum := (sum rol 1) + word;
        end loop;
        put(X"12", X"00000040");
        wait_for(7, 64, 5 ms, "check");
        fetch(6);  fetch(8);  fetch(9);
        assert w(8) = sum and w(6) = X"00F00000" and w(9) = 0
            report "ROM words: " & to_hstring(w(8)) & " wanted " & to_hstring(sum) severity failure;

        -- An address on the C128's side must go nowhere: p_rules watches.
        put(X"10", X"00020000");
        put(X"11", X"12345678");
        -- Only the right key resets the C128, unarmed too, for as long as set.
        put(X"A8", X"C128D21F");
        put(X"A8", X"00000000");
        wait for 10 us;
        assert host_reset = '0' and host_reset'last_event > 1 ms report "reset without the key" severity failure;
        t0 := now;
        put(X"A8", c_key);
        wait for 1 us;
        assert host_reset = '1' and buffer_en = '0' report "no reset" severity failure;
        fetch(16#F1#);
        fetch(16#F0#);
        wait until host_reset = '0' for 200 us;
        assert host_reset = '0' and now - t0 > 100 us and now - t0 < 150 us
            report "reset lasted " & time'image(now - t0) severity failure;
        fetch(9);
        assert w(9) = 0 report "the firmware got the reset command" severity failure;

        -- Running needs the arm command first, with the right key.
        put(X"13", X"00000000");
        put(X"A7", X"C128D21F");
        put(X"13", X"00000000");
        wait for 1 ms;
        fetch(1);  fetch(16#F0#);
        assert w(1) = 4 and w(16#F0#)(18) = '0' and w(16#F0#)(16) = '0' report "ran without arming" severity failure;

        permitted <= true;
        put(X"A7", c_key);
        wait for 100 us;
        fetch(16#F0#);
        assert w(16#F0#)(18) = '1' and buffer_en = '0' and dman_oe = '0'
            report "arming alone must not open the gate" severity failure;
        put(X"13", X"00000000");
        wait_for(1, 5, 1 ms, "run");
        assert buffer_en = '1' report "gate" severity failure;
        report "running at " & time'image(now);

        -- "M8": it stopped the C128, ran a routine on it and knew the answer.
        for i in 0 to 400 loop
            fetch(16#F0#);
            n := to_integer(w(16#F0#)(8 downto 0));
            exit when n >= 2;
            wait for 200 us;
        end loop;
        for i in 0 to 5 loop fetch(16#80# + i); end loop;
        for i in 0 to 23 loop
            if i < n then
                text(i + 1) := character'val(to_integer(w(16#80# + i / 4)(8*(i mod 4) + 6 downto 8*(i mod 4))));
            end if;
        end loop;
        report "trace """ & text & """, host writes " & integer'image(writes) & ", reads " &
               integer'image(reads) & ", least setup " & time'image(setup_min) & ", least hold " & time'image(hold_min);
        assert text(1 to 2) = "M8" and detections = 1 report "takeover" severity failure;

        -- A reset lets go of the C128, and does not take it back at the end.
        rstn <= '0';
        wait for 20 us;
        assert dman = '1' and (or addr_oe) = '0' and rwn_oe = '0' report "holds on in a reset" severity failure;
        rstn <= '1';
        wait until dman = '0' for 500 us;
        assert dman = '1' and (or addr_oe) = '0' and rwn_oe = '0' report "grabs the bus after a reset" severity failure;

        -- The same from the reset command.
        wait for 200 us;
        put(X"A8", c_key);
        wait for 20 us;
        assert host_reset = '1' and dman = '1' and (or addr_oe) = '0' and rwn_oe = '0'
            report "holds on in a commanded reset" severity failure;
        wait until host_reset = '0' for 200 us;
        assert host_reset = '0' report "commanded reset does not end" severity failure;
        wait until dman = '0' for 500 us;
        assert dman = '1' and (or addr_oe) = '0' and rwn_oe = '0'
            report "grabs the bus after a commanded reset" severity failure;

        -- Taking permission back lets go at once.
        put(X"A7", X"00000000");
        wait for 1 us;
        permitted <= false;
        wait for 200 us;
        assert dman = '1' and buffer_en = '0' report "still holding on" severity failure;
        report "tb_scpu_system PASS";
        done <= true;
        wait;
    end process;
end architecture;

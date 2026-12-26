-- Run one random program on two SuperCPU cores, with g_register_access off and
-- on. Both must make the same memory writes in the same order and leave the
-- same bytes in the C128. Memory is a slow, irregular model of the U2+L's.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.stop;
library work;
use work.mem_bus_pkg.all;
use work.dma_bus_pkg.all;

entity tb_register_access is
generic ( g_program : string; g_c64 : std_logic := '0'; g_turbo : std_logic := '1' );
end entity;

architecture sim of tb_register_access is
    type t_bytes is array(natural range <>) of std_logic_vector(7 downto 0);
    type t_words is array(natural range <>) of std_logic_vector(31 downto 0);
    type t_pair is array(0 to 1) of natural;
    constant c_max : natural := 200000;

    impure function program return t_bytes is
        file f : text open read_mode is g_program;
        variable l : line;
        variable v : std_logic_vector(7 downto 0);
        variable r : t_bytes(0 to 8191);
    begin
        for i in r'range loop
            readline(f, l); hread(l, v); r(i) := v;
        end loop;
        return r;
    end function;

    -- $2Fx0000, and $0F00000 where C64 mode finds its ROMs. Every bank holds
    -- the program at $8000 and its reset vector.
    impure function memory return t_bytes is
        constant p : t_bytes(0 to 8191) := program;
        variable m : t_bytes(0 to 16#FFFFF#) := (others => X"00");
    begin
        for bank in 0 to 15 loop
            next when bank > 0 and bank < 10;
            m(bank*65536 + 16#8000# to bank*65536 + 16#9FFF#) := p;
            for k in 0 to 7 loop
                if k /= 4 then
                    m(bank*65536 + k*8192 + 16#1FFC#) := X"00";
                    m(bank*65536 + k*8192 + 16#1FFD#) := X"80";
                end if;
            end loop;
        end loop;
        return m;
    end function;

    type t_log is protected
        procedure add(who : natural; w : std_logic_vector(31 downto 0));
        impure function writes return natural;
        procedure host_write(who, a : natural; d : std_logic_vector(7 downto 0));
        impure function host_equal return boolean;
    end protected;
    type t_log is protected body
        type t_logs is array(0 to 1) of t_words(0 to c_max);
        type t_hosts is array(0 to 1) of t_bytes(0 to 65535);
        variable logs : t_logs;
        variable n : t_pair := (0, 0);
        variable hosts : t_hosts := (others => (others => X"00"));
        procedure add(who : natural; w : std_logic_vector(31 downto 0)) is
        begin
            logs(who)(n(who)) := w;
            if n(1 - who) > n(who) then
                assert logs(0)(n(who)) = logs(1)(n(who))
                    report "write " & integer'image(n(who)) & " differs: direct " &
                           to_hstring(logs(0)(n(who))) & ", registered " &
                           to_hstring(logs(1)(n(who))) severity failure;
            end if;
            n(who) := n(who) + 1;
        end procedure;
        impure function writes return natural is
        begin
            assert n(0) = n(1) report "different number of writes" severity failure;
            return n(0);
        end function;
        procedure host_write(who, a : natural; d : std_logic_vector(7 downto 0)) is
        begin
            hosts(who)(a) := d;
        end procedure;
        impure function host_equal return boolean is
        begin
            return hosts(0) = hosts(1);
        end function;
    end protected body;
    shared variable log : t_log;

    signal clock : std_logic := '0';
    signal reset : std_logic := '1';
    signal done  : std_logic_vector(0 to 1) := "00";
    signal clocks, steps : t_pair := (0, 0);
    type t_pcs is array(0 to 1) of std_logic_vector(23 downto 0);
    signal pc : t_pcs;
begin
    clock <= not clock after 10 ns;
    reset <= '0' after 400 ns;

    g_core: for i in 0 to 1 generate
        signal core_req, mem_req : t_mem_req_32;
        signal mem_resp  : t_mem_resp_32 := c_mem_resp_32_init;
        signal dma_req   : t_dma_req;
        signal dma_resp  : t_dma_resp := c_dma_resp_init;
        signal phi2_tick, phi2_fall : std_logic := '0';
        signal busy      : natural := 0;
        signal reply     : natural := 0;
        signal word      : std_logic_vector(31 downto 0);
        signal reply_tag : std_logic_vector(7 downto 0);
        signal opfetch, last_opfetch : std_logic := '0';
    begin
        i_core: entity work.scpu128_core
            generic map ( g_clock_hz => 50_000_000, g_register_access => i = 1 )
            port map (
                clock => clock, reset => reset, enable => '1', soft_reset => '0',
                host_owned => '1', host_c64 => g_c64, irq_n => '1', nmi_n => '1',
                mirror_off => '0', col80 => '1', reg_echo => '0',
                mem_req => core_req, mem_resp => mem_resp,
                dma_req => dma_req, dma_resp => dma_resp, c128_stopped => '1',
                phi2_tick => phi2_tick, phi2_fall => phi2_fall, trust_rom => '1',
                turbo => g_turbo, jiffy => '0', debug_opfetch => opfetch,
                debug_addr => pc(i),
                perf_debug_select => "000000", vdc_debug_select => "000000" );

        i_once: entity work.request_once
            port map ( clock => clock, core_req => core_req, mem_req => mem_req, mem_resp => mem_resp );

        -- Accept in the same clock when free, as memreq_halfrate2 does.
        process(mem_req, busy, reply, word, reply_tag)
        begin
            mem_resp <= c_mem_resp_32_init;
            if busy = 0 and mem_req.request = '1' then
                mem_resp.rack <= '1';
                mem_resp.rack_tag <= mem_req.tag;
            end if;
            if reply = 1 then
                mem_resp.dack_tag <= reply_tag;
                mem_resp.data <= word;
            end if;
        end process;

        process(clock)
            variable mem  : t_bytes(0 to 16#FFFFF#) := memory;
            variable a    : natural;
            variable rnd  : unsigned(15 downto 0) := X"ACE1";
            variable prev : std_logic := '0';
        begin
            if rising_edge(clock) then
                rnd := rnd(14 downto 0) & (rnd(15) xor rnd(13) xor rnd(12) xor rnd(10));
                if busy > 0 then busy <= busy - 1; end if;
                if reply > 0 then reply <= reply - 1; end if;
                if mem_resp.rack = '1' then
                    assert prev = '0' or mem_req.read_writen = '0'
                        report "back-to-back read" severity failure;
                    a := to_integer(mem_req.address(19 downto 2)) * 4;
                    if mem_req.read_writen = '1' then
                        assert reply <= 1 report "read while one is outstanding" severity failure;
                        word <= mem(a+3) & mem(a+2) & mem(a+1) & mem(a);
                        reply_tag <= mem_req.tag;
                        reply <= 4 + to_integer(rnd(1 downto 0));
                        busy <= 1 + to_integer(rnd(2 downto 2));
                    else
                        for k in 0 to 3 loop
                            if mem_req.byte_en(k) = '1' then
                                mem(a+k) := mem_req.data(8*k+7 downto 8*k);
                                if done(i) = '0' and reset = '0' then
                                    log.add(i, std_logic_vector(to_unsigned(a+k, 24)) & mem(a+k));
                                end if;
                                if (a+k) mod 65536 = 16#3FFF# and mem(a+k) = X"5A" then
                                    done(i) <= '1';
                                end if;
                            end if;
                        end loop;
                        busy <= 1 + to_integer(rnd(3 downto 2));
                    end if;
                end if;
                prev := mem_resp.rack;
                last_opfetch <= opfetch;
                if opfetch = '1' and last_opfetch = '0' then steps(i) <= steps(i) + 1; end if;
                if done(i) = '0' and reset = '0' then clocks(i) <= clocks(i) + 1; end if;
            end if;
        end process;

        -- The C128's bus: one access per 1 MHz period.
        process(clock)
            variable phase, reads : natural := 0;
            variable active, rd   : boolean := false;
            variable addr         : unsigned(15 downto 0);
        begin
            if rising_edge(clock) then
                phase := (phase + 1) mod 50;
                phi2_fall <= '0'; phi2_tick <= '0';
                dma_resp <= c_dma_resp_init;
                if phase = 0 then
                    phi2_fall <= '1';
                    if active and rd then
                        dma_resp.dack <= '1';
                        reads := reads + 1;
                        dma_resp.data <= std_logic_vector(to_unsigned(reads * 37 mod 256, 8));
                    end if;
                    active := false;
                elsif phase = 25 then
                    phi2_tick <= '1';
                elsif phase = 18 and not active and dma_req.request = '1' then
                    dma_resp.rack <= '1';
                    active := true;
                    rd := dma_req.read_writen = '1';
                    addr := dma_req.address;
                    if not rd then
                        log.host_write(i, to_integer(addr), dma_req.data);
                    end if;
                end if;
            end if;
        end process;
    end generate;

    -- How far it got, for a run that is cut short.
    process
    begin
        wait for 500 us;
        report "clocks " & integer'image(clocks(0)) & " " & integer'image(clocks(1)) &
               ", instructions " & integer'image(steps(0)) & " " & integer'image(steps(1)) &
               ", at " & to_hstring(pc(0)) & " " & to_hstring(pc(1));
    end process;

    process
    begin
        wait until done = "11" for 60 ms;
        assert done = "11" report "program did not finish: " & to_string(done) severity failure;
        wait for 1 ms;      -- let the queued screen writes drain
        assert log.host_equal report "the C128's memory differs" severity failure;
        report "tb_register_access PASS: " & integer'image(log.writes) & " writes; clocks direct " &
               integer'image(clocks(0)) & ", registered " & integer'image(clocks(1));
        stop;
    end process;
end architecture;

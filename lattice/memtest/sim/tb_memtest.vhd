-- Runs the real firmware on the real CPU against simple models of the DDR2
-- registers and memory, and reads the mailbox through a JTAG model.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- Stand-in for the ECP5 JTAG block: outputs change just after JTCK rises,
-- and JTDI lags JSHIFT by a clock, as measured on the board.
entity JTAGG is
    port (
        JTDO1, JTDO2 : in std_logic;
        JTDI, JTCK, JRTI1, JRTI2, JSHIFT, JUPDATE, JRSTN, JCE1, JCE2 : out std_logic );
end entity;

library ieee;
use ieee.std_logic_1164.all;

package tb_jtag is
    signal tck, tdi, tdo, shift, ce : std_logic := '0';
end package;

library ieee;
use ieee.std_logic_1164.all;
use work.tb_jtag.all;

architecture model of JTAGG is
begin
    JTCK    <= tck;
    JTDI    <= tdi'delayed(1 ns) when rising_edge(tck);
    JSHIFT  <= shift;
    JCE1    <= ce;
    JCE2    <= '0';
    JRTI1   <= '0';
    JRTI2   <= '0';
    JUPDATE <= '0';
    JRSTN   <= '1';
    tdo     <= JTDO1;
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mem_bus_pkg.all;
use work.io_bus_pkg.all;
use work.tb_jtag.all;

entity tb_memtest is
    generic ( g_fault : natural := 0 );     -- 1: bad cell, 2: DM ignored
end entity;

architecture tb of tb_memtest is
    constant c_log2  : natural := 12;
    signal clock     : std_logic := '0';
    signal reset     : std_logic := '1';
    signal done      : boolean := false;
    signal mem_req   : t_mem_req_32;
    signal mem_resp  : t_mem_resp_32 := c_mem_resp_32_init;
    signal ddr_req   : t_io_req;
    signal ddr_resp  : t_io_resp := c_io_resp_init;
    signal status    : std_logic_vector(127 downto 0) := X"00000004000000030000000250000001";
begin
    clock <= not clock after 10 ns when not done;
    reset <= '0' after 200 ns;

    dut: entity work.memtest_cpu
        generic map ( g_size_log2 => c_log2 )
        port map ( clock => clock, reset => reset, mem_req => mem_req, mem_resp => mem_resp,
                   ddr_req => ddr_req, ddr_resp => ddr_resp, status => status );

    p_mem: process(clock)
        type t_mem is array (0 to 2**(c_log2 - 2) - 1) of std_logic_vector(31 downto 0);
        type t_tags is array (0 to 4) of std_logic_vector(7 downto 0);
        type t_data is array (0 to 4) of std_logic_vector(31 downto 0);
        variable mem  : t_mem;
        variable tags : t_tags := (others => X"00");
        variable data : t_data;
        variable a    : natural;
    begin
        if rising_edge(clock) then
            tags(1 to 4) := tags(0 to 3);  tags(0) := X"00";
            data(1 to 4) := data(0 to 3);
            mem_resp.rack     <= '0';
            mem_resp.rack_tag <= X"00";
            if mem_req.request = '1' and mem_resp.rack = '0' then
                assert mem_req.address < 2**c_log2 report "address out of range" severity failure;
                a := to_integer(mem_req.address(c_log2 - 1 downto 2));
                mem_resp.rack     <= '1';
                mem_resp.rack_tag <= mem_req.tag;
                if mem_req.read_writen = '1' then
                    tags(0) := mem_req.tag;
                    data(0) := mem(a);
                    if g_fault = 1 and a = 16#2BC# then
                        data(0)(17) := '0';
                    end if;
                else
                    for i in 0 to 3 loop
                        if mem_req.byte_en(i) = '1' or g_fault = 2 then
                            mem(a)(8*i + 7 downto 8*i) := mem_req.data(8*i + 7 downto 8*i);
                        end if;
                    end loop;
                end if;
            end if;
            mem_resp.dack_tag <= tags(4);
            mem_resp.data     <= data(4);
        end if;
    end process;

    -- Registers: the clock phase crosses 0x80 after 5 steps, and burst
    -- detection works for read delay 1, clock select 2 to 4 only.
    p_ddr: process(clock)
        variable phase : natural := 16#70#;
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
        variable w    : t_words;
        variable got  : std_logic_vector(63 downto 0);
        variable send : std_logic_vector(63 downto 0);

        procedure tick(s, c, d : std_logic) is
        begin
            wait for 100 ns;  tck <= '1';
            wait for 1 ns;    shift <= s;  ce <= c;  tdi <= d;
            wait for 99 ns;   tck <= '0';
        end procedure;

        procedure scan(addr : natural) is
        begin
            send := (others => '0');
            send(38 downto 31) := std_logic_vector(to_unsigned(addr, 8));
            tick('0', '1', '0');                    -- capture
            for i in 0 to 63 loop
                tick('1', '1', send(i));
                wait for 0 ns;
                got(i) := tdo;                      -- before the shift lands
            end loop;
            for i in 0 to 5 loop
                tick('0', '0', '0');
            end loop;
        end procedure;

        procedure fetch(addr : natural) is
        begin
            scan(addr);
            scan(addr);
            assert got(63 downto 40) = X"5CDB2A" and unsigned(got(39 downto 32)) = addr
                report "mailbox frame " & to_hstring(got) & " for " & integer'image(addr) severity failure;
            w(addr) := unsigned(got(31 downto 0));
        end procedure;
    begin
        wait for 1 us;
        loop
            wait for 500 us;
            fetch(8);
            exit when w(8) >= 2;
            assert now < 400 ms report "timeout" severity failure;
        end loop;
        for i in 0 to 47 loop fetch(i); end loop;
        fetch(16#F0#);  fetch(16#F3#);
        report "fault" & integer'image(g_fault) & ": state " & to_hstring(w(1)) &
               " choice " & to_hstring(w(4)) & " steps " & to_hstring(w(5)) &
               " passes " & to_hstring(w(8)) & " errors " & to_hstring(w(9)) &
               " first " & to_hstring(w(10)) & " want " & to_hstring(w(11)) & " got " & to_hstring(w(12)) &
               " phase " & to_hstring(w(13)) & " bits " & to_hstring(w(14)) &
               " wr " & to_hstring(w(17)) & " rd " & to_hstring(w(18));
        assert w(0) = X"5C128D02" and w(1) = 3 and w(4) = X"0000010B"
            report "firmware did not calibrate as expected" severity failure;
        assert w(16#F0#) = X"50000001" and w(16#F3#) = X"00000004" report "status words" severity failure;
        case g_fault is
            when 0 => assert w(9) = 0 report "false errors" severity failure;
            when 1 => assert w(9) > 0 and w(10) = X"00000AF0" and w(14) = X"00020000"
                          report "bad cell not found" severity failure;
            when others => assert w(9) > 0 and w(13) = X"00000040"
                          report "byte-enable fault not found" severity failure;
        end case;
        report "PASS";
        done <= true;
        wait;
    end process;
end architecture;

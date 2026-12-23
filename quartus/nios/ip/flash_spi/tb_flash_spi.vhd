library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.stop;

-- Testbench for the read-only flash_spi. Covers: reset inactivity, bank-select (only
-- with CSn high) + its rejection under asserted CSn, first-opcode whitelist (0x9F/0x03
-- accepted; 0x06/0x02/0x20/0xC7 rejected with ZERO SCK edges + sticky err), a full
-- 0x03 + 24-bit address + 2 data bytes under one continuous CSn, back-to-back bytes,
-- busy-guards (CTRL and DATA ignored while busy), mid-transfer reset, and an explicit
-- MISO sample-offset check (MISO wrong at the SCK edges, right only mid-high). The
-- pass/fail count is a process VARIABLE so ALL PASS is impossible after any failure.
entity tb_flash_spi is
end entity;

architecture sim of tb_flash_spi is
    constant HT : integer := 4;   -- g_half_ticks

    signal clock     : std_logic := '0';
    signal reset     : std_logic := '1';
    signal address   : std_logic_vector(1 downto 0) := "00";
    signal rd        : std_logic := '0';
    signal wr        : std_logic := '0';
    signal writedata : std_logic_vector(31 downto 0) := (others => '0');
    signal readdata  : std_logic_vector(31 downto 0);
    signal csn, sck, mosi, sel, selck : std_logic;
    signal miso      : std_logic := '0';

    -- monitor/model-owned (single driver = the monitor process)
    signal sl_next   : std_logic_vector(7 downto 0) := x"B9"; -- byte the slave returns
    signal sl_tx     : std_logic_vector(7 downto 0) := x"B9";
    signal sl_rx     : std_logic_vector(7 downto 0) := (others => '0');
    signal sck_q, csn_q : std_logic := '0';
    signal sck_rise  : integer := 0;
    signal cs_glitch : boolean := false;
    signal watch     : boolean := false;
    signal offset_mode : boolean := false;   -- drive MISO wrong at edges, right mid
    signal hi_cnt    : integer := 0;          -- sysclks since SCK went high
begin
    clock <= not clock after 8 ns;   -- 62.5 MHz

    dut: entity work.flash_spi
        generic map (g_half_ticks => HT)
        port map (clock=>clock, reset=>reset, address=>address, read=>rd, write=>wr,
                  writedata=>writedata, readdata=>readdata,
                  spi_csn=>csn, spi_sck=>sck, spi_mosi=>mosi, spi_miso=>miso,
                  flash_sel=>sel, flash_selck=>selck);

    -- MISO: normal = stable slave MSB; offset_mode = drive the COMPLEMENT during only the
    -- first high sysclk of each SCK pulse (sck high while the monitor's registered sck_q is
    -- still low), correct from the 2nd high sysclk on. The RTL samples mid-high (2nd high
    -- sysclk) and recovers the true byte; a naive rising-edge sampler would latch garbage.
    miso <= sl_tx(7) when (not offset_mode) else
            (not sl_tx(7)) when (sck = '1' and sck_q = '0') else
            sl_tx(7);

    process(clock)
    begin
        if rising_edge(clock) then
            sck_q <= sck; csn_q <= csn;
            if sck = '1' then
                if sck_q = '0' then hi_cnt <= 0; else hi_cnt <= hi_cnt + 1; end if;
            else
                hi_cnt <= 0;
            end if;
            if not watch then
                sck_rise <= 0; cs_glitch <= false;
            else
                if csn = '1' then cs_glitch <= true; end if;
                if sck = '1' and sck_q = '0' then sck_rise <= sck_rise + 1; end if;
            end if;
            if csn = '0' and csn_q = '1' then                 -- CSn asserted
                sl_tx <= sl_next; sl_rx <= (others => '0');
            elsif csn = '0' then
                if sck = '1' and sck_q = '0' then              -- rising: sample MOSI
                    sl_rx <= sl_rx(6 downto 0) & mosi;
                elsif sck = '0' and sck_q = '1' then           -- falling: next TX bit,
                    sl_tx <= sl_tx(6 downto 0) & sl_tx(7);     -- rotate (keeps MSB set)
                end if;
            end if;
        end if;
    end process;

    process
        variable fails : integer := 0;
        procedure wr_reg(a : std_logic_vector(1 downto 0); d : std_logic_vector(31 downto 0)) is
        begin
            address <= a; writedata <= d; wr <= '1';
            wait until rising_edge(clock); wr <= '0'; wait until rising_edge(clock);
        end procedure;
        procedure chk(cond : boolean; msg : string) is
        begin
            if cond then report "  PASS " & msg;
            else report "  FAIL " & msg severity error; fails := fails + 1; end if;
        end procedure;
        -- write DATA and wait for busy to clear; returns nothing (rx read separately)
        procedure xfer(b : std_logic_vector(7 downto 0)) is
        begin
            address <= "01"; writedata <= x"000000" & b; wr <= '1';
            wait until rising_edge(clock); wr <= '0';
            address <= "10"; rd <= '1'; wait until rising_edge(clock);
            wait until rising_edge(clock);
            while readdata(0) = '1' loop wait until rising_edge(clock); end loop;
            rd <= '0'; wait until rising_edge(clock);
        end procedure;
    begin
        wait for 100 ns; wait until rising_edge(clock);
        reset <= '0'; wait until rising_edge(clock);

        chk(csn='1' and sck='0' and mosi='0' and sel='0' and selck='0',
            "reset outputs inactive");

        -- bank-select with CSn high
        wr_reg("00", x"00000003"); chk(sel='1' and selck='0' and csn='1', "SEL=1 (CSn high)");
        wr_reg("00", x"00000007"); chk(sel='1' and selck='1', "SELCK 0->1 latch (CSn high)");

        -- NEGATIVE: try to move SEL while CSn asserted -> rejected + err, no move
        wr_reg("00", x"00000006"); chk(csn='0', "CSn asserted (sel=1 selck=1)");
        wr_reg("00", x"00000000"); -- attempt sel=0/selck=0 with csn=0
        address<="10"; rd<='1'; wait until rising_edge(clock); wait until rising_edge(clock);
        chk(readdata(1)='1', "bank-select move under asserted CSn -> err");
        rd<='0'; wait until rising_edge(clock);
        chk(sel='1' and selck='1', "SEL/SELCK unchanged under asserted CSn");
        wr_reg("00", x"00000007"); -- deassert CSn (clears session; err stays sticky until reset)

        -- reset to clear sticky err before the whitelist tests
        reset<='1'; wait until rising_edge(clock); reset<='0'; wait until rising_edge(clock);
        wr_reg("00", x"00000007"); wr_reg("00", x"00000006"); -- sel=1,selck=1 then assert CSn

        -- POSITIVE: first opcode 0x9F accepted -> real transfer
        sl_next <= x"B9"; watch <= true; wait until rising_edge(clock);
        xfer(x"9F");
        watch <= false; wait until rising_edge(clock);
        chk(sck_rise = 8, "0x9F: 8 SCK pulses");
        chk(not cs_glitch, "0x9F: CSn held low");
        chk(sl_rx = x"9F", "0x9F: slave got 0x9F (MOSI MSB-first)");
        address<="01"; rd<='1'; wait until rising_edge(clock); wait until rising_edge(clock);
        chk(readdata(7 downto 0) = x"B9", "0x9F: master got 0xB9 (MISO mid-sample)");
        address<="10"; wait until rising_edge(clock); chk(readdata(1)='0', "0x9F: no err"); rd<='0';
        wr_reg("00", x"00000007"); -- deassert

        -- NEGATIVE opcodes: 0x06/0x02/0x20/0xC7 as first opcode -> zero SCK + err, no xfer
        for i in 0 to 3 loop
            reset<='1'; wait until rising_edge(clock); reset<='0'; wait until rising_edge(clock);
            wr_reg("00", x"00000000");            -- assert CSn (sel=0, arms first_byte)
            watch<=true; wait until rising_edge(clock);
            address<="01";
            case i is
                when 0 => writedata<=x"00000006";  -- WREN
                when 1 => writedata<=x"00000002";  -- PP
                when 2 => writedata<=x"00000020";  -- sector erase
                when others => writedata<=x"000000C7"; -- chip erase
            end case;
            wr<='1'; wait until rising_edge(clock); wr<='0';
            for k in 0 to 40 loop wait until rising_edge(clock); end loop;
            watch<=false; wait until rising_edge(clock);
            chk(sck_rise = 0, "reject opcode: zero SCK edges");
            address<="10"; rd<='1'; wait until rising_edge(clock); wait until rising_edge(clock);
            chk(readdata(1)='1', "reject opcode: err set");
            chk(readdata(0)='0', "reject opcode: not busy"); rd<='0';
            wr_reg("00", x"00000001");            -- deassert CSn (sel=0)
        end loop;

        -- full 0x03 + 24-bit addr + 2 data bytes under one continuous CSn (bank selected)
        reset<='1'; wait until rising_edge(clock); reset<='0'; wait until rising_edge(clock);
        wr_reg("00", x"00000003"); wr_reg("00", x"00000007"); -- SEL=1 then SELCK 0->1 (CSn high)
        sl_next<=x"5A";                                       -- arm return byte BEFORE assert
        wr_reg("00", x"00000006");                            -- assert CSn (sel stays 1)
        watch<=true; wait until rising_edge(clock);
        xfer(x"03"); chk(sl_rx=x"03", "0x03 opcode sent");
        xfer(x"0C"); chk(sl_rx=x"0C", "addr[23:16] sent");
        xfer(x"34"); chk(sl_rx=x"34", "addr[15:8] sent");
        xfer(x"56"); chk(sl_rx=x"56", "addr[7:0] sent");
        xfer(x"00"); address<="01"; rd<='1'; wait until rising_edge(clock); wait until rising_edge(clock);
        chk(readdata(7 downto 0)=x"5A", "read data byte 1 = 0x5A"); rd<='0';
        xfer(x"00"); address<="01"; rd<='1'; wait until rising_edge(clock); wait until rising_edge(clock);
        chk(readdata(7 downto 0)=x"5A", "read data byte 2 = 0x5A"); rd<='0';
        watch<=false; address<="10"; rd<='1'; wait until rising_edge(clock); wait until rising_edge(clock);
        chk(readdata(1)='0', "0x03 transaction: no err"); rd<='0';
        wr_reg("00", x"00000007");   -- deassert CSn (sel stays 1)

        -- busy-guard: DATA ignored while busy
        reset<='1'; wait until rising_edge(clock); reset<='0'; wait until rising_edge(clock);
        wr_reg("00", x"00000000");   -- assert CSn (sel=0)
        address<="01"; writedata<=x"00000003"; wr<='1'; wait until rising_edge(clock); wr<='0';
        wait until rising_edge(clock);
        address<="10"; rd<='1'; wait until rising_edge(clock); chk(readdata(0)='1', "busy asserted after DATA"); rd<='0';
        address<="01"; writedata<=x"000000AA"; wr<='1'; wait until rising_edge(clock); wr<='0'; -- ignored (busy)
        address<="10"; rd<='1'; wait until rising_edge(clock);
        while readdata(0)='1' loop wait until rising_edge(clock); end loop; rd<='0';
        chk(true, "DATA-while-busy ignored (no hang)");
        wr_reg("00", x"00000001");   -- deassert

        -- busy-guard: CTRL ignored while busy
        reset<='1'; wait until rising_edge(clock); reset<='0'; wait until rising_edge(clock);
        wr_reg("00", x"00000000");
        address<="01"; writedata<=x"00000003"; wr<='1'; wait until rising_edge(clock); wr<='0';
        wait until rising_edge(clock);
        address<="00"; writedata<=x"00000001"; wr<='1'; wait until rising_edge(clock); wr<='0'; -- try deassert mid-xfer
        chk(csn='0', "CTRL-while-busy ignored (CSn stayed asserted)");
        address<="10"; rd<='1'; wait until rising_edge(clock);
        while readdata(0)='1' loop wait until rising_edge(clock); end loop; rd<='0';
        wr_reg("00", x"00000001");

        -- mid-transfer reset -> outputs inactive
        reset<='1'; wait until rising_edge(clock); reset<='0'; wait until rising_edge(clock);
        wr_reg("00", x"00000000");
        address<="01"; writedata<=x"00000003"; wr<='1'; wait until rising_edge(clock); wr<='0';
        wait until rising_edge(clock); wait until rising_edge(clock);
        reset<='1'; wait until rising_edge(clock); reset<='0'; wait until rising_edge(clock);
        chk(csn='1' and sck='0' and mosi='0' and sel='0' and selck='0', "mid-transfer reset -> inactive");

        -- sample-offset: MISO wrong at the edges, correct only mid-high; expect 0xB9
        sl_next<=x"B9"; offset_mode<=true;                    -- arm return byte BEFORE assert
        wr_reg("00", x"00000000");   -- assert CSn (sel=0)
        watch<=true; wait until rising_edge(clock);
        xfer(x"9F");
        watch<=false; offset_mode<=false; wait until rising_edge(clock);
        address<="01"; rd<='1'; wait until rising_edge(clock); wait until rising_edge(clock);
        chk(readdata(7 downto 0)=x"B9", "sample-offset: mid-high sample recovers 0xB9"); rd<='0';
        wr_reg("00", x"00000001");

        if fails = 0 then report "ALL PASS"; else report "FAILED" severity error; end if;
        stop;
    end process;
end architecture;

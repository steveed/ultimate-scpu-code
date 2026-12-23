library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.stop;

library work;
use work.mem_bus_pkg.all;
use work.dma_bus_pkg.all;

-- Exercise the SuperCPU DOS timed IEC byte through scpu128_core's real memory,
-- ready, and DMA-request paths. The older bare-P65C816 test could not see a
-- missed prepare window or an extra host period inserted while an I/O access
-- waited for the physical C128 bus.
entity tb_scpu128_jiffy_cadence is
end entity;

architecture sim of tb_scpu128_jiffy_cadence is
    constant c_c128_ram0_base : unsigned(25 downto 0) :=
        to_unsigned(16#2FB0000#, 26);
    constant c_c128_rom_base : unsigned(25 downto 0) :=
        to_unsigned(16#2FC0000#, 26);

    signal clock       : std_logic := '0';
    signal reset       : std_logic := '1';
    signal mem_req     : t_mem_req_32;
    signal mem_resp    : t_mem_resp_32 := c_mem_resp_32_init;
    signal dma_req     : t_dma_req;
    signal dma_resp    : t_dma_resp := c_dma_resp_init;
    signal phi2_tick   : std_logic := '0';
    signal phi2_fall   : std_logic := '0';
    signal phase       : unsigned(5 downto 0) := (others => '0');
    signal host_cycle  : natural := 0;
    signal dma_active  : std_logic := '0';
    signal dma_read    : std_logic := '1';
    signal dma_addr    : unsigned(15 downto 0) := (others => '0');
    signal dd00_count  : natural := 0;
    signal test_done   : std_logic := '0';
    signal result_seen : std_logic := '0';
    signal debug_addr  : std_logic_vector(23 downto 0);

    function program_byte(a : unsigned(15 downto 0))
        return std_logic_vector is
    begin
        case to_integer(a) is
        -- CMD DOS 2.04 receive cadence from $E468 onward. The initial PLA is
        -- replaced by LDA #$00 so the timing sequence is self-contained.
        when 16#8000# => return X"A9"; -- LDA #$00
        when 16#8001# => return X"00";
        when 16#8002# => return X"8D"; -- STA $DD00
        when 16#8003# => return X"00";
        when 16#8004# => return X"DD";
        when 16#8005# => return X"85"; -- STA $A4
        when 16#8006# => return X"A4";
        when 16#8007# => return X"09"; -- ORA #$20
        when 16#8008# => return X"20";
        when 16#8009# => return X"48"; -- PHA
        when 16#800A# => return X"EA"; -- NOP
        when 16#800B# => return X"EA"; -- NOP
        when 16#800C# => return X"0D"; -- ORA $DD00
        when 16#800D# => return X"00";
        when 16#800E# => return X"DD";
        when 16#800F# => return X"4A"; -- LSR A
        when 16#8010# => return X"4A";
        when 16#8011# => return X"EA"; -- NOP
        when 16#8012# => return X"0D"; -- ORA $DD00
        when 16#8013# => return X"00";
        when 16#8014# => return X"DD";
        when 16#8015# => return X"4A";
        when 16#8016# => return X"4A";
        when 16#8017# => return X"45"; -- EOR $A4
        when 16#8018# => return X"A4";
        when 16#8019# => return X"4D"; -- EOR $DD00
        when 16#801A# => return X"00";
        when 16#801B# => return X"DD";
        when 16#801C# => return X"4A";
        when 16#801D# => return X"4A";
        when 16#801E# => return X"45"; -- EOR $A4
        when 16#801F# => return X"A4";
        when 16#8020# => return X"4D"; -- EOR $DD00
        when 16#8021# => return X"00";
        when 16#8022# => return X"DD";
        when 16#8023# => return X"85"; -- STA $A4
        when 16#8024# => return X"A4";
        when 16#8025# => return X"68"; -- PLA
        when 16#8026# => return X"2C"; -- BIT $DD00
        when 16#8027# => return X"00";
        when 16#8028# => return X"DD";
        when 16#8029# => return X"8D"; -- STA $DD00
        when 16#802A# => return X"00";
        when 16#802B# => return X"DD";
        when 16#802C# => return X"4C"; -- JMP $802C
        when 16#802D# => return X"2C";
        when 16#802E# => return X"80";
        when 16#FFFC# => return X"00";
        when 16#FFFD# => return X"80";
        when others   => return X"EA";
        end case;
    end function;

    function read_word(addr : unsigned(25 downto 0))
        return std_logic_vector is
        variable value : std_logic_vector(31 downto 0) := (others => '0');
        variable base  : unsigned(15 downto 0);
    begin
        if addr(25 downto 16) = c_c128_rom_base(25 downto 16) then
            base := addr(15 downto 0);
            for i in 0 to 3 loop
                value(i * 8 + 7 downto i * 8) :=
                    program_byte(base + to_unsigned(i, base'length));
            end loop;
        end if;
        return value;
    end function;
begin
    clock <= not clock after 8 ns;

    i_core: entity work.scpu128_core
        port map (
            clock          => clock,
            reset          => reset,
            enable         => '1',
            soft_reset     => '0',
            host_owned     => '1',
            irq_n          => '1',
            mirror_off     => '0',
            col80          => '1',
            reg_echo       => '0',
            nmi_n          => '1',
            mem_req        => mem_req,
            mem_resp       => mem_resp,
            dma_req        => dma_req,
            dma_resp       => dma_resp,
            c128_stopped   => '1',
            phi2_tick      => phi2_tick,
            phi2_fall      => phi2_fall,
            trust_rom      => '1',
            jiffy_slow     => '1',
            jiffy_critical => '1',
            running        => open,
            heartbeat      => open,
            halted         => open,
            debug_addr     => debug_addr,
            debug_sp       => open,
            debug_opfetch  => open,
            debug_din      => open,
            debug_dout     => open,
            debug_flags    => open,
            debug_reset_vector_l => open,
            debug_reset_vector_h => open,
            debug_first0_l => open,
            debug_first0_h => open,
            debug_first0_data => open,
            debug_first1_l => open,
            debug_first1_h => open,
            debug_first1_data => open,
            debug_read_count => open,
            debug_extra    => open,
            c64_mode_out   => open,
            turbo          => '1',
            jiffy          => '1',
            iec_active_out => open,
            rom_slow_active => open,
            dirty_latch    => '0',
            dirty_group    => (others => '0'),
            dirty_lo       => open,
            dirty_hi       => open,
            dirty_busy     => open,
            dirty_done     => open,
            perf_latch     => '0',
            perf_debug_select => (others => '0'),
            perf_debug_data => open,
            fetch_flush    => '0',
            vdc_debug_select => (others => '0'),
            vdc_debug_data => open);

    -- One-clock synchronous backing-memory response, matching the existing
    -- minimal-memory test and the core's normal cache-fill contract.
    process(clock)
    begin
        if rising_edge(clock) then
            mem_resp <= c_mem_resp_32_init;
            if mem_req.request = '1' then
                mem_resp.rack     <= '1';
                mem_resp.rack_tag <= mem_req.tag;
                mem_resp.dack_tag <= mem_req.tag;
                if mem_req.read_writen = '1' then
                    mem_resp.data <= read_word(mem_req.address);
                elsif mem_req.address(15 downto 0) = X"00A4" and
                      mem_req.data(7 downto 0) /= X"00"
                then
                    assert mem_req.data(7 downto 0) = X"E4"
                        report "full core reconstructed " &
                               to_hstring(mem_req.data(7 downto 0)) &
                               ", expected E4"
                        severity failure;
                    result_seen <= '1';
                end if;
            end if;
            if reset = '1' then
                mem_resp <= c_mem_resp_32_init;
                result_seen <= '0';
            end if;
        end if;
    end process;

    -- A 64-system-clock host period. prepare_dma is represented by phase 23:
    -- requests present by then rack in this period, and reads dack at the next
    -- falling edge exactly as slot_master_v4 does.
    process(clock)
        variable last_dd00 : natural := 0;
        variable delta     : natural;
    begin
        if rising_edge(clock) then
            phi2_fall    <= '0';
            phi2_tick    <= '0';
            dma_resp.rack <= '0';
            dma_resp.dack <= '0';
            dma_resp.data <= X"00";

            if phase = 63 then
                phase <= (others => '0');
            else
                phase <= phase + 1;
            end if;

            if phase = 0 then
                phi2_fall <= '1';
                host_cycle <= host_cycle + 1;
                if dma_active = '1' then
                    if dma_addr = X"DD00" then
                        if dd00_count > 0 then
                            delta := host_cycle - last_dd00;
                            report "physical DD00 interval " &
                                integer'image(dd00_count) & " = " &
                                integer'image(delta) & " host cycles";
                        end if;
                        last_dd00 := host_cycle;
                        dd00_count <= dd00_count + 1;
                        if dd00_count = 6 then
                            test_done <= '1';
                        end if;
                    end if;
                    if dma_read = '1' then
                        dma_resp.dack <= '1';
                        case dd00_count is
                        when 1 => dma_resp.data <= X"00";
                        when 2 => dma_resp.data <= X"40";
                        when 3 => dma_resp.data <= X"80";
                        when 4 => dma_resp.data <= X"C0";
                        when others => dma_resp.data <= X"00";
                        end case;
                    end if;
                    dma_active <= '0';
                end if;
            elsif phase = 32 then
                phi2_tick <= '1';
            elsif phase = 23 and dma_active = '0' and dma_req.request = '1' then
                dma_resp.rack <= '1';
                dma_active <= '1';
                dma_read <= dma_req.read_writen;
                dma_addr <= dma_req.address;
            end if;

            if reset = '1' then
                phase       <= (others => '0');
                host_cycle  <= 0;
                dma_active  <= '0';
                dma_read    <= '1';
                dma_addr    <= (others => '0');
                dd00_count  <= 0;
                test_done   <= '0';
                last_dd00   := 0;
            end if;
        end if;
    end process;

    process
    begin
        wait for 200 ns;
        reset <= '0';
        wait until test_done = '1' for 2 ms;
        assert test_done = '1'
            report "timed byte did not complete; PC=" & to_hstring(debug_addr)
            severity failure;
        assert result_seen = '1'
            report "full core did not store the reconstructed byte"
            severity failure;
        report "tb_scpu128_jiffy_cadence PASS";
        stop;
    end process;
end architecture;

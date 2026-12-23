library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.stop;

library work;
use work.mem_bus_pkg.all;
use work.dma_bus_pkg.all;

-- Run the DOS 2.04 receive inner loop through both scpu128_core and the real
-- slot-master response registers. The separate core and slot-master benches
-- cannot expose a stale value crossing that boundary.
entity tb_scpu128_jiffy_integrated is
end entity;

architecture sim of tb_scpu128_jiffy_integrated is
    constant c_c128_ram0_base : unsigned(25 downto 0) :=
        to_unsigned(16#2FB0000#, 26);
    constant c_c128_rom_base : unsigned(25 downto 0) :=
        to_unsigned(16#2FC0000#, 26);

    signal clock       : std_logic := '0';
    signal reset       : std_logic := '1';
    signal mem_req     : t_mem_req_32;
    signal mem_resp    : t_mem_resp_32 := c_mem_resp_32_init;
    signal dma_req     : t_dma_req;
    signal dma_resp    : t_dma_resp;
    signal phase       : unsigned(5 downto 0) := (others => '0');
    signal phi2        : std_logic := '0';
    signal phi2_tick   : std_logic := '0';
    signal phi2_fall   : std_logic := '0';
    signal prepare_dma : std_logic := '0';
    signal sample_addr : std_logic := '0';
    signal address_out : std_logic_vector(15 downto 0);
    signal address_tri : std_logic;
    signal rwn_out     : std_logic;
    signal data_in     : std_logic_vector(7 downto 0) := X"00";
    signal read_index  : natural range 0 to 5 := 0;
    signal result_seen : std_logic := '0';
    signal debug_addr  : std_logic_vector(23 downto 0);
    signal debug_payload_status : std_logic_vector(7 downto 0);
    signal debug_payload_a4     : std_logic_vector(7 downto 0);
    signal debug_payload_data   : std_logic_vector(7 downto 0);

    function program_byte(a : unsigned(15 downto 0))
        return std_logic_vector is
    begin
        case to_integer(a) is
        -- DOS 2.04 $E468-$E493, relocated to $8000. The four reads should
        -- reconstruct $E4 from $00/$40/$80/$C0.
        when 16#8000# => return X"A9"; -- LDA #$00 (PLA replacement)
        when 16#8001# => return X"00";
        when 16#8002# => return X"8D"; -- STA $DD00
        when 16#8003# => return X"00";
        when 16#8004# => return X"DD";
        when 16#8005# => return X"85"; -- STA $A4
        when 16#8006# => return X"A4";
        when 16#8007# => return X"09"; -- ORA #$20
        when 16#8008# => return X"20";
        when 16#8009# => return X"48"; -- PHA
        when 16#800A# => return X"EA";
        when 16#800B# => return X"EA";
        when 16#800C# => return X"0D"; -- ORA $DD00
        when 16#800D# => return X"00";
        when 16#800E# => return X"DD";
        when 16#800F# => return X"4A";
        when 16#8010# => return X"4A";
        when 16#8011# => return X"EA";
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
        when 16#8025# => return X"A5"; -- LDA $A4
        when 16#8026# => return X"A4";
        when 16#8027# => return X"8D"; -- STA $1C01 (first BASIC payload byte)
        when 16#8028# => return X"01";
        when 16#8029# => return X"1C";
        when 16#802A# => return X"4C"; -- JMP $802A
        when 16#802B# => return X"2A";
        when 16#802C# => return X"80";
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

    with read_index select data_in <=
        X"00" when 0,
        X"40" when 1,
        X"80" when 2,
        X"C0" when 3,
        X"00" when others;

    i_core: entity work.scpu128_core
        port map (
            clock => clock, reset => reset, enable => '1', soft_reset => '0',
            host_owned => '1', irq_n => '1', mirror_off => '0', col80 => '1',
            reg_echo => '0', nmi_n => '1', mem_req => mem_req,
            mem_resp => mem_resp, dma_req => dma_req, dma_resp => dma_resp,
            c128_stopped => '1', phi2_tick => phi2_tick,
            phi2_fall => phi2_fall, trust_rom => '1', jiffy_slow => '1',
            jiffy_critical => '1', running => open, heartbeat => open,
            halted => open, debug_addr => debug_addr, debug_sp => open,
            debug_opfetch => open, debug_din => open, debug_dout => open,
            debug_flags => open, debug_reset_vector_l => open,
            debug_reset_vector_h => open, debug_first0_l => open,
            debug_first0_h => open, debug_first0_data => open,
            debug_first1_l => debug_payload_status,
            debug_first1_h => debug_payload_a4,
            debug_first1_data => debug_payload_data, debug_read_count => open,
            debug_extra => open, c64_mode_out => open, turbo => '1',
            jiffy => '1', iec_active_out => open, rom_slow_active => open,
            dirty_latch => '0',
            dirty_group => (others => '0'), dirty_lo => open,
            dirty_hi => open, dirty_busy => open, dirty_done => open,
            perf_latch => '0', perf_debug_select => (others => '0'),
            perf_debug_data => open, fetch_flush => '0',
            vdc_debug_select => (others => '0'), vdc_debug_data => open);

    i_master: entity work.slot_master_v4
        generic map (g_start_in_stopped_state => true)
        port map (
            clock => clock, reset => reset, DMAn => open, BA => '1',
            RWn_in => '1', RWn_out => rwn_out, RWn_tri => open,
            ADDRESS_out => address_out, ADDRESS_tri_h => address_tri,
            ADDRESS_tri_l => open, DATA_in => data_in, DATA_out => open,
            DATA_tri => open, vic_cycle => '0', dma_data_out => '1',
            ba_writes => '0', phi2_recovered => phi2,
            phi2_tick => phi2_tick, prepare_dma => prepare_dma,
            do_sample_addr => sample_addr, do_io_event => '0',
            reu_dma_n => '1', cmd_if_freeze => '0', refresh_due => '0',
            jiffy_critical => '1', wr_tail => "00000", exrom_assert => open,
            game_arm => open, game_hold => open, dma_req => dma_req,
            dma_resp => dma_resp, stop_cond => "10", c64_stop => '1',
            c64_stopped => open, dma_io_active => open, dma_busy => open);

    -- Synchronous backing memory used by the core for ROM and RAM.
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
                else
                    report "RAM write " & to_hstring(mem_req.address) &
                           " data=" & to_hstring(mem_req.data) &
                           " be=" & to_hstring(mem_req.byte_en);
                    if mem_req.address(15 downto 0) = X"1C00" and
                       mem_req.byte_en = "0010"
                    then
                        assert mem_req.data(15 downto 8) = X"E4"
                            report "integrated bus path corrupted Jiffy byte"
                            severity failure;
                        result_seen <= '1';
                    end if;
                end if;
            end if;
            if reset = '1' then
                mem_resp <= c_mem_resp_32_init;
                result_seen <= '0';
            end if;
        end if;
    end process;

    -- 64 system clocks per host cycle. Requests are captured during PHI1 at
    -- phase 23; the physical CPU phase starts at 32 and ends at phase 0.
    process(clock)
    begin
        if rising_edge(clock) then
            phi2_tick   <= '0';
            phi2_fall   <= '0';
            prepare_dma <= '0';
            sample_addr <= '0';

            if phase = 63 then
                phase <= (others => '0');
            else
                phase <= phase + 1;
            end if;

            if phase = 0 then
                phi2_fall <= '1';
                phi2 <= '0';
            elsif phase = 23 then
                prepare_dma <= '1';
            elsif phase = 32 then
                phi2 <= '1';
                phi2_tick <= '1';
                sample_addr <= '1';
            end if;

            if dma_resp.dack = '1' and read_index < 5 then
                report "DMA read " & integer'image(read_index) &
                       " returned " & to_hstring(dma_resp.data);
                read_index <= read_index + 1;
            end if;

            if reset = '1' then
                phase <= (others => '0');
                phi2 <= '0';
                read_index <= 0;
            end if;
        end if;
    end process;

    process
    begin
        wait for 200 ns;
        reset <= '0';
        wait until result_seen = '1' for 2 ms;
        assert result_seen = '1'
            report "integrated byte did not complete; PC=" &
                   to_hstring(debug_addr)
            severity failure;
        wait until rising_edge(clock);
        assert debug_payload_status(1 downto 0) = "11" and
               debug_payload_a4 = X"E4" and debug_payload_data = X"E4"
            report "one-shot payload observer did not preserve receiver/store data"
            severity failure;
        report "tb_scpu128_jiffy_integrated PASS";
        stop;
    end process;
end architecture;

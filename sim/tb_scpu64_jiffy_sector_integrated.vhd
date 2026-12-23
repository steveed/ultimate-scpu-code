library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.stop;

library work;
use work.mem_bus_pkg.all;
use work.dma_bus_pkg.all;

-- Exercise the C64 DOS 2.04 sector receiver through the core, dynamic Jiffy
-- guard, posted-mirror queue, and physical slot master. The older integrated
-- test forces the guard high and therefore cannot test entry or byte tails.
entity tb_scpu64_jiffy_sector_integrated is
end entity;

architecture sim of tb_scpu64_jiffy_sector_integrated is
    constant c_ram0_base : unsigned(25 downto 0) :=
        to_unsigned(16#2FB0000#, 26);
    constant c_c128_rom_base : unsigned(25 downto 0) :=
        to_unsigned(16#2FC0000#, 26);
    constant c_c64_rom_base : unsigned(25 downto 0) :=
        to_unsigned(16#2FD0000#, 26);
    constant c_cpu_rom_base : unsigned(25 downto 0) :=
        to_unsigned(16#0F00000#, 26);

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
    signal data_in     : std_logic_vector(7 downto 0) := X"FF";
    signal data_out    : std_logic_vector(7 downto 0);
    signal dma_io_active : std_logic;

    signal c64_mode      : std_logic;
    signal rom_slow      : std_logic;
    signal io_done       : std_logic;
    signal jiffy_slow    : std_logic;
    signal jiffy_critical : std_logic;
    signal guard_status  : std_logic_vector(7 downto 0);
    signal guard_fifth   : std_logic_vector(7 downto 0);
    signal guard_ticks   : std_logic_vector(7 downto 0);

    signal protocol_phase : natural range 0 to 7 := 0;
    signal shadow_count   : natural range 0 to 16 := 0;
    signal mirror_count   : natural range 0 to 16 := 0;
    signal predrive_seen  : std_logic := '0';
    signal debug_addr     : std_logic_vector(23 downto 0);
    signal debug_opfetch  : std_logic;
    signal rwn_tri        : std_logic;
    signal irq_n          : std_logic := '1';
    signal irq_ack_seen   : std_logic := '0';
    signal irq_returned   : std_logic := '0';
    signal cpu_rom_vector_seen : std_logic := '0';
    signal vic_shadow_seen : std_logic := '0';
    signal irq_entry_debug : std_logic_vector(7 downto 0);
    signal irq_progress_debug : std_logic_vector(7 downto 0);

    -- Match the real DDR fabric more closely: requests are accepted first and
    -- read data returns several clocks later.  The old zero-latency model hid
    -- bugs in the request/response handoff around interrupt-vector fetches.
    signal mem_read_pending : std_logic := '0';
    signal mem_read_delay   : natural range 0 to 7 := 0;
    signal mem_read_addr    : unsigned(25 downto 0) := (others => '0');
    signal mem_read_tag     : std_logic_vector(7 downto 0) := X"00";

    type t_stack_ram is array (0 to 255) of std_logic_vector(7 downto 0);
    signal stack_ram : t_stack_ram := (others => X"00");

    function program_byte(a : unsigned(15 downto 0))
        return std_logic_vector is
        variable p : unsigned(15 downto 0) := a;
    begin
        -- $E000 remains ROM-visible on both sides of the C128-to-C64 mode
        -- switch. Normalize it to the compact $8000 labels used below.
        if a >= X"E000" and a <= X"E048" then
            p := a - X"6000";
        end if;
        case to_integer(p) is
        -- Enter C64 mode, then use the ROM's $D072 slow-mode scope.
        when 16#8000# => return X"A9"; -- LDA #$40
        when 16#8001# => return X"40";
        when 16#8002# => return X"8D"; -- STA $D505
        when 16#8003# => return X"05";
        when 16#8004# => return X"D5";
        when 16#8005# => return X"4C"; -- JMP $E049; VIC readback probe
        when 16#8006# => return X"49";
        when 16#8007# => return X"E0";
        when 16#8008# => return X"EA";
        when 16#8009# => return X"EA";
        when 16#800A# => return X"A2"; -- LDX #$27 (DATA active)
        when 16#800B# => return X"27";
        when 16#800C# => return X"A0"; -- LDY #$00
        when 16#800D# => return X"00";

        -- DOS 2.04 $F7B1-$F7E6, relocated to $800E. The raster read is
        -- retained; fixed $D012/$B1 values take the BCC path immediately.
        when 16#800E# => return X"38"; -- SEC
        when 16#800F# => return X"AD"; -- LDA $D012
        when 16#8010# => return X"12";
        when 16#8011# => return X"D0";
        when 16#8012# => return X"E5"; -- SBC $B1
        when 16#8013# => return X"B1";
        when 16#8014# => return X"90"; -- BCC next
        when 16#8015# => return X"00";
        when 16#8016# => return X"A5"; -- LDA $B2
        when 16#8017# => return X"B2";
        when 16#8018# => return X"8E"; -- STX $DD00
        when 16#8019# => return X"00";
        when 16#801A# => return X"DD";
        when 16#801B# => return X"2C"; -- BIT $DD00
        when 16#801C# => return X"00";
        when 16#801D# => return X"DD";
        when 16#801E# => return X"50"; -- BVC $801B
        when 16#801F# => return X"FB";
        when 16#8020# => return X"EA"; -- NOP
        when 16#8021# => return X"8D"; -- STA $DD00
        when 16#8022# => return X"00";
        when 16#8023# => return X"DD";
        when 16#8024# => return X"0D"; -- ORA $DD00 (sample 1)
        when 16#8025# => return X"00";
        when 16#8026# => return X"DD";
        when 16#8027# => return X"4A"; -- LSR
        when 16#8028# => return X"4A"; -- LSR
        when 16#8029# => return X"EA"; -- NOP
        when 16#802A# => return X"0D"; -- ORA $DD00 (sample 2)
        when 16#802B# => return X"00";
        when 16#802C# => return X"DD";
        when 16#802D# => return X"4A"; -- LSR
        when 16#802E# => return X"4A"; -- LSR
        when 16#802F# => return X"45"; -- EOR $B2
        when 16#8030# => return X"B2";
        when 16#8031# => return X"4D"; -- EOR $DD00 (sample 3)
        when 16#8032# => return X"00";
        when 16#8033# => return X"DD";
        when 16#8034# => return X"4A"; -- LSR
        when 16#8035# => return X"4A"; -- LSR
        when 16#8036# => return X"45"; -- EOR $B2
        when 16#8037# => return X"B2";
        when 16#8038# => return X"4D"; -- EOR $DD00 (sample 4)
        when 16#8039# => return X"00";
        when 16#803A# => return X"DD";
        when 16#803B# => return X"99"; -- STA $1C00,Y
        when 16#803C# => return X"00";
        when 16#803D# => return X"1C";
        when 16#803E# => return X"C8"; -- INY
        when 16#803F# => return X"C0"; -- CPY #$10
        when 16#8040# => return X"10";
        when 16#8041# => return X"D0"; -- BNE $800E
        when 16#8042# => return X"CB";
        -- Accept the pending IRQ while the $D072 System-1-MHz scope is still
        -- active. The CPU-ROM dispatcher, not this code, closes the scope.
        when 16#8043# => return X"58"; -- CLI
        when 16#8044# => return X"EA"; -- idle loop
        when 16#8045# => return X"4C";
        when 16#8046# => return X"44";
        when 16#8047# => return X"E0";

        -- Write $3B to the VIC, then model a corrupted physical read whose
        -- raster bit is valid but whose seven writable bits are zero. The C64
        -- core must return $BB and preserve the normal physical bus cycle.
        when 16#E049# => return X"A9"; -- LDA #$3B
        when 16#E04A# => return X"3B";
        when 16#E04B# => return X"8D"; -- STA $D011
        when 16#E04C# => return X"11";
        when 16#E04D# => return X"D0";
        when 16#E04E# => return X"AD"; -- LDA $D011
        when 16#E04F# => return X"11";
        when 16#E050# => return X"D0";
        when 16#E051# => return X"8D"; -- STA $00B3
        when 16#E052# => return X"B3";
        when 16#E053# => return X"00";
        when 16#E054# => return X"A9"; -- LDA #$00
        when 16#E055# => return X"00";
        when 16#E056# => return X"8D"; -- STA $D072
        when 16#E057# => return X"72";
        when 16#E058# => return X"D0";
        when 16#E059# => return X"4C"; -- JMP $E00A
        when 16#E05A# => return X"0A";
        when 16#E05B# => return X"E0";

        -- Compact stand-in for CMD's $FC94 CPU-ROM IRQ dispatcher. It
        -- acknowledges CIA1, closes the System-1-MHz scope, then returns.
        when 16#FC94# => return X"AD"; -- LDA $DC0D
        when 16#FC95# => return X"0D";
        when 16#FC96# => return X"DC";
        when 16#FC97# => return X"8D"; -- STA $D073
        when 16#FC98# => return X"73";
        when 16#FC99# => return X"D0";
        when 16#FC9A# => return X"40"; -- RTI

        -- Stock C64 IRQ entry. The B-flag test is important: a hardware IRQ
        -- must branch to the normal handler, never the BRK path.
        when 16#FF48# => return X"48"; -- PHA
        when 16#FF49# => return X"8A"; -- TXA
        when 16#FF4A# => return X"48"; -- PHA
        when 16#FF4B# => return X"98"; -- TYA
        when 16#FF4C# => return X"48"; -- PHA
        when 16#FF4D# => return X"BA"; -- TSX
        when 16#FF4E# => return X"BD"; -- LDA $0104,X
        when 16#FF4F# => return X"04";
        when 16#FF50# => return X"01";
        when 16#FF51# => return X"29"; -- AND #$10
        when 16#FF52# => return X"10";
        when 16#FF53# => return X"F0"; -- BEQ normal IRQ
        when 16#FF54# => return X"03";
        when 16#FF55# => return X"4C"; -- BRK failure loop
        when 16#FF56# => return X"55";
        when 16#FF57# => return X"FF";
        when 16#FF58# => return X"AD"; -- LDA $DC0D; physical IRQ ack
        when 16#FF59# => return X"0D";
        when 16#FF5A# => return X"DC";
        when 16#FF5B# => return X"68"; -- PLA / TAY
        when 16#FF5C# => return X"A8";
        when 16#FF5D# => return X"68"; -- PLA / TAX
        when 16#FF5E# => return X"AA";
        when 16#FF5F# => return X"68"; -- PLA / RTI
        when 16#FF60# => return X"40";
        when 16#FFFC# => return X"00";
        when 16#FFFD# => return X"E0";
        when 16#FFFE# => return X"48";
        when 16#FFFF# => return X"FF";
        when others   => return X"EA";
        end case;
    end function;

    impure function read_word(addr : unsigned(25 downto 0))
        return std_logic_vector is
        variable value : std_logic_vector(31 downto 0) := (others => '0');
        variable base  : unsigned(15 downto 0);
        variable byte_addr : unsigned(15 downto 0);
    begin
        if addr(25 downto 16) = c_cpu_rom_base(25 downto 16) then
            base := addr(15 downto 0);
            for i in 0 to 3 loop
                byte_addr := base + to_unsigned(i, base'length);
                case to_integer(byte_addr) is
                when 16#FFFE# => value(i * 8 + 7 downto i * 8) := X"94";
                when 16#FFFF# => value(i * 8 + 7 downto i * 8) := X"FC";
                when others   => value(i * 8 + 7 downto i * 8) := X"00";
                end case;
            end loop;
        elsif addr(25 downto 16) = c_c128_rom_base(25 downto 16) or
           addr(25 downto 16) = c_c64_rom_base(25 downto 16)
        then
            base := addr(15 downto 0);
            for i in 0 to 3 loop
                value(i * 8 + 7 downto i * 8) :=
                    program_byte(base + to_unsigned(i, base'length));
            end loop;
        elsif addr(25 downto 16) = c_ram0_base(25 downto 16) then
            base := addr(15 downto 0);
            for i in 0 to 3 loop
                byte_addr := base + to_unsigned(i, base'length);
                if byte_addr(15 downto 8) = X"01" then
                    value(i * 8 + 7 downto i * 8) :=
                        stack_ram(to_integer(byte_addr(7 downto 0)));
                elsif byte_addr = X"00B1" then
                    value(i * 8 + 7 downto i * 8) := X"2F";
                elsif byte_addr = X"00B2" then
                    value(i * 8 + 7 downto i * 8) := X"07";
                end if;
            end loop;
        end if;
        return value;
    end function;
begin
    clock <= not clock after 8 ns;

    -- Model the C64 Ultimax I/O selection: the real chip drives only while
    -- the slot master asserts its io-cycle /GAME intent.
    process(all)
    begin
        data_in <= X"FF";
        if dma_io_active = '1' then
            if address_out = X"D011" then
                data_in <= X"80";
            elsif address_out = X"D012" then
                data_in <= X"00";
            elsif address_out = X"DD00" then
                case protocol_phase is
                when 1 => data_in <= X"40"; -- handshake BIT: CLK released
                when 3 => data_in <= X"00"; -- timed pair 1
                when 4 => data_in <= X"40"; -- timed pair 2
                when 5 => data_in <= X"80"; -- timed pair 3
                when 6 => data_in <= X"C0"; -- timed pair 4
                when others => data_in <= X"00";
                end case;
            elsif address_out = X"DC0D" then
                data_in <= X"81";
            end if;
        end if;
    end process;

    i_core: entity work.scpu128_core
        port map (
            clock => clock, reset => reset, enable => '1', soft_reset => '0',
            host_owned => '1', irq_n => irq_n, mirror_off => '0',
            mmu_stall => (others => '0'), host_c64 => c64_mode, col80 => '1',
            reg_echo => '0', nmi_n => '1', mem_req => mem_req,
            mem_resp => mem_resp, dma_req => dma_req, dma_resp => dma_resp,
            c128_stopped => '1', phi2_tick => phi2_tick,
            phi2_fall => phi2_fall, trust_rom => '1',
            jiffy_slow => jiffy_slow, jiffy_critical => jiffy_critical,
            running => open, heartbeat => open, halted => open,
            debug_addr => debug_addr, debug_sp => open,
            debug_opfetch => debug_opfetch, debug_din => open, debug_dout => open,
            debug_flags => open, debug_reset_vector_l => open,
            debug_reset_vector_h => open, debug_first0_l => irq_entry_debug,
            debug_first0_h => irq_progress_debug, debug_first0_data => open,
            debug_first1_l => open, debug_first1_h => open,
            debug_first1_data => open, debug_read_count => open,
            debug_extra => open, c64_mode_out => c64_mode, turbo => '1',
            jiffy => '1', iec_active_out => open,
            rom_slow_active => rom_slow, dirty_latch => '0',
            dirty_group => (others => '0'), dirty_lo => open,
            dirty_hi => open, dirty_busy => open, dirty_done => open,
            perf_latch => '0', perf_debug_select => (others => '0'),
            perf_debug_data => open, fetch_flush => '0',
            vdc_debug_select => (others => '0'), vdc_debug_data => open);

    i_guard: entity work.jiffy_timing_guard
        port map (
            clock => clock, reset => reset, enable => '1',
            c128_mode => not c64_mode, bulk_enable => rom_slow,
            phi2_tick => phi2_tick, io_done => io_done,
            io_read => dma_req.read_writen,
            io_address => std_logic_vector(dma_req.address),
            io_write_data => dma_req.data, io_read_data => dma_resp.data,
            slow_force => jiffy_slow, critical => jiffy_critical,
            debug_status => guard_status, debug_fifth => guard_fifth,
            debug_ticks => guard_ticks);

    i_master: entity work.slot_master_v4
        generic map (g_start_in_stopped_state => true)
        port map (
            clock => clock, reset => reset, DMAn => open, BA => '1',
            RWn_in => '1', RWn_out => rwn_out, RWn_tri => rwn_tri,
            ADDRESS_out => address_out, ADDRESS_tri_h => address_tri,
            ADDRESS_tri_l => open, DATA_in => data_in,
            DATA_out => data_out, DATA_tri => open, vic_cycle => '0',
            dma_data_out => '1', ba_writes => '0',
            phi2_recovered => phi2, phi2_tick => phi2_tick,
            prepare_dma => prepare_dma, do_sample_addr => sample_addr,
            do_io_event => '0', reu_dma_n => '1', cmd_if_freeze => '0',
            refresh_due => '0', jiffy_critical => jiffy_critical,
            -- Enable the existing late-PHI1 address presentation. The working
            -- RAD implementation establishes address before asserting /GAME
            -- at the CPU-half edge; production firmware enables the same
            -- address-only predrive after the physical C64 handoff completes.
            wr_tail => "10100", exrom_assert => open, game_arm => open,
            game_hold => open, dma_req => dma_req, dma_resp => dma_resp,
            stop_cond => "10", c64_stop => '1', c64_stopped => open,
            dma_io_active => dma_io_active, dma_busy => open);

    io_done <= '1' when dma_req.io_cycle = '1' and
        ((dma_req.read_writen = '1' and dma_resp.dack = '1') or
         (dma_req.read_writen = '0' and dma_resp.rack = '1'))
        else '0';

    -- Delayed synchronous backing memory. Destination stores go to SDRAM
    -- first and are then posted to the host mirror queue by the core.
    process(clock)
        variable stored : std_logic_vector(7 downto 0);
    begin
        if rising_edge(clock) then
            mem_resp <= c_mem_resp_32_init;
            if mem_read_pending = '1' then
                if mem_read_delay = 0 then
                    mem_resp.data     <= read_word(mem_read_addr);
                    mem_resp.dack_tag <= mem_read_tag;
                    mem_read_pending  <= '0';
                else
                    mem_read_delay <= mem_read_delay - 1;
                end if;
            elsif mem_req.request = '1' then
                mem_resp.rack     <= '1';
                mem_resp.rack_tag <= mem_req.tag;
                if mem_req.read_writen = '1' and
                   mem_req.address = c_cpu_rom_base + X"00FFFC"
                then
                    cpu_rom_vector_seen <= '1';
                end if;
                if mem_req.read_writen = '1' then
                    mem_read_addr    <= mem_req.address;
                    mem_read_tag     <= mem_req.tag;
                    mem_read_delay   <= 5;
                    mem_read_pending <= '1';
                elsif mem_req.address(15 downto 8) = X"1C" then
                    stored := X"00";
                    for i in 0 to 3 loop
                        if mem_req.byte_en(i) = '1' then
                            stored := mem_req.data(i * 8 + 7 downto i * 8);
                        end if;
                    end loop;
                    assert stored = X"E2"
                        report "sector receiver reconstructed " &
                               to_hstring(stored) & ", expected E2"
                        severity failure;
                    if shadow_count < 16 then
                        shadow_count <= shadow_count + 1;
                    end if;
                elsif mem_req.address(15 downto 8) = X"01" then
                    for i in 0 to 3 loop
                        if mem_req.byte_en(i) = '1' then
                            stack_ram(to_integer(mem_req.address(7 downto 0)) + i) <=
                                mem_req.data(i * 8 + 7 downto i * 8);
                        end if;
                    end loop;
                elsif mem_req.address(15 downto 2) =
                      to_unsigned(16#2C#, 14)
                then
                    stored := X"00";
                    for i in 0 to 3 loop
                        if mem_req.byte_en(i) = '1' then
                            stored := mem_req.data(i * 8 + 7 downto i * 8);
                        end if;
                    end loop;
                    assert stored = X"BB"
                        report "C64 $D011 read lost its shadow control bits: " &
                               to_hstring(stored)
                        severity failure;
                    vic_shadow_seen <= '1';
                end if;
            end if;
            if reset = '1' then
                mem_resp <= c_mem_resp_32_init;
                mem_read_pending <= '0';
                mem_read_delay <= 0;
                shadow_count <= 0;
                cpu_rom_vector_seen <= '0';
                vic_shadow_seen <= '0';
            end if;
        end if;
    end process;

    -- 64 clocks per host period. Protocol state advances only when the
    -- physical slot transaction completes, just as the guard does.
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

            if phi2 = '0' and phase > to_unsigned(24, phase'length) and
               address_tri = '1' and
               address_out = X"DD00"
            then
                assert rwn_tri = '0'
                    report "R/W was driven during the VIC/PHI1 predrive window"
                    severity failure;
                predrive_seen <= '1';
            end if;

            if dma_resp.rack = '1' and dma_req.read_writen = '0' then
                if dma_req.io_cycle = '1' and dma_req.address = X"DD00" then
                    if shadow_count = 0 then
                        report "first-byte DD00 write phase=" &
                               integer'image(protocol_phase) & " at " &
                               time'image(now);
                    end if;
                    if dma_req.data(5) = '1' then
                        protocol_phase <= 1;
                    elsif protocol_phase = 2 then
                        protocol_phase <= 3;
                    end if;
                elsif dma_req.io_cycle = '0' and
                      dma_req.address(15 downto 8) = X"1C"
                then
                    assert jiffy_critical = '0'
                        report "posted mirror entered a timed IEC byte"
                        severity failure;
                    if mirror_count < 16 then
                        mirror_count <= mirror_count + 1;
                    end if;
                end if;
            end if;


            if dma_resp.dack = '1' and dma_req.read_writen = '1' and
               dma_req.address = X"DD00"
            then
                if shadow_count = 0 then
                    report "first-byte DD00 read phase=" &
                           integer'image(protocol_phase) & " at " &
                           time'image(now);
                end if;
                if protocol_phase = 1 then
                    protocol_phase <= 2;
                elsif protocol_phase >= 3 and protocol_phase < 7 then
                    protocol_phase <= protocol_phase + 1;
                end if;
            end if;

            if dma_resp.dack = '1' and dma_req.read_writen = '1' and
               dma_req.address = X"DC0D"
            then
                irq_ack_seen <= '1';
            end if;

            if debug_opfetch = '1' and debug_addr(15 downto 0) = X"E044" and
               irq_ack_seen = '1'
            then
                irq_returned <= '1';
            end if;

            if reset = '1' then
                phase <= (others => '0');
                phi2 <= '0';
                protocol_phase <= 0;
                mirror_count <= 0;
                predrive_seen <= '0';
                irq_ack_seen <= '0';
                irq_returned <= '0';
            end if;
        end if;
    end process;

    -- Present the timer interrupt as soon as the final received byte reaches
    -- shadow RAM. This deliberately overlaps the posted-write drain and the
    -- bulk guard's closing boundary.
    process
    begin
        wait until reset = '0';
        wait until shadow_count = 16;
        irq_n <= '0';
        wait until irq_ack_seen = '1';
        irq_n <= '1';
        wait;
    end process;

    process
    begin
        wait for 200 ns;
        reset <= '0';
        wait until shadow_count = 16 and mirror_count = 16 for 5 ms;
        assert shadow_count = 16
            report "sector loop did not store 16 bytes; PC=" &
                   to_hstring(debug_addr) & " guard=" &
                   to_hstring(guard_status)
            severity failure;
        assert mirror_count = 16
            report "posted mirrors did not drain after sector bytes"
            severity failure;
        assert predrive_seen = '1'
            report "slot master never presented the C64 I/O address before PHI2"
            severity failure;
        assert guard_status(7) = '0'
            report "C64 sector guard timed out" severity failure;
        wait until irq_returned = '1' for 500 us;
        assert irq_ack_seen = '1'
            report "IRQ handler never reached physical CIA1 ICR; PC=" &
                   to_hstring(debug_addr) severity failure;
        assert irq_returned = '1'
            report "IRQ handler did not return; PC=" & to_hstring(debug_addr)
            severity failure;
        assert cpu_rom_vector_seen = '1'
            report "IRQ vector was not rerouted to SuperCPU ROM bank $F8"
            severity failure;
        assert vic_shadow_seen = '1'
            report "C64 $D011 shadow readback probe did not complete"
            severity failure;
        assert irq_entry_debug = X"00"
            report "IRQ incorrectly entered the ordinary $FF48 KERNAL handler"
            severity failure;
        wait until rom_slow = '0' for 100 us;
        assert rom_slow = '0'
            report "$D073 did not close the ROM slow-mode scope"
            severity failure;
        report "tb_scpu64_jiffy_sector_integrated PASS";
        stop;
    end process;
end architecture;

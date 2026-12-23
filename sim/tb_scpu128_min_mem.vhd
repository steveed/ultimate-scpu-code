library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.stop;

library work;
use work.mem_bus_pkg.all;
use work.dma_bus_pkg.all;

entity tb_scpu128_min_mem is
end entity;

architecture sim of tb_scpu128_min_mem is
    signal clock            : std_logic := '0';
    signal reset            : std_logic := '1';
    signal mem_req          : t_mem_req_32;
    signal mem_resp         : t_mem_resp_32 := c_mem_resp_32_init;
    signal dma_req          : t_dma_req;
    signal vector_seen      : std_logic;
    signal loop_seen        : std_logic;
    signal screen_write_cnt : unsigned(7 downto 0);
    signal debug_addr       : std_logic_vector(23 downto 0);
begin
    clock <= not clock after 10 ns;

    i_core: entity work.scpu128_core
        port map (
            clock          => clock,
            reset          => reset,
            enable         => '1',
            soft_reset     => '0',
            host_owned     => '1',
            irq_n          => '1',
            mirror_off     => '1',
            col80          => '1',
            reg_echo       => '0',
            nmi_n          => '1',
            mem_req        => mem_req,
            mem_resp       => mem_resp,
            dma_req        => dma_req,
            dma_resp       => c_dma_resp_init,
            c128_stopped   => '1',
            phi2_tick      => '0',
            phi2_fall      => '0',
            trust_rom      => '1',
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

    i_mem: entity work.scpu128_min_mem
        port map (
            clock            => clock,
            reset            => reset,
            mem_req          => mem_req,
            mem_resp         => mem_resp,
            vector_seen      => vector_seen,
            loop_seen        => loop_seen,
            screen_write_cnt => screen_write_cnt);

    process
    begin
        wait for 200 ns;
        reset <= '0';

        wait until screen_write_cnt = to_unsigned(4, screen_write_cnt'length)
            for 500 us;

        assert vector_seen = '1'
            report "reset vector was not fetched from the C128 ROM shadow base"
            severity failure;
        assert loop_seen = '1'
            report "tiny loop was not fetched from the C128 ROM shadow base"
            severity failure;
        assert screen_write_cnt >= to_unsigned(4, screen_write_cnt'length)
            report "tiny loop did not write C128 RAM0 $0400"
            severity failure;

        report "PASS scpu128 minmem: vector_seen=1 loop_seen=1 screen_write_cnt="
            & integer'image(to_integer(screen_write_cnt));
        stop;
    end process;

    process(clock)
        variable req_count : natural := 0;
    begin
        if rising_edge(clock) then
            if reset = '1' then
                req_count := 0;
            elsif mem_req.request = '1' and req_count < 40 then
                report "REQ " & integer'image(req_count)
                    & " a=" & to_hstring(std_logic_vector(mem_req.address))
                    & " rw=" & std_logic'image(mem_req.read_writen)
                    & " be=" & to_hstring(mem_req.byte_en)
                    & " d=" & to_hstring(mem_req.data)
                    & " pc=" & to_hstring(debug_addr);
                req_count := req_count + 1;
            end if;
        end if;
    end process;
end architecture;

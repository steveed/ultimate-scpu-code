library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.stop;

library work;
use work.dma_bus_pkg.all;

entity tb_slot_master_write_ack is
end entity;

architecture sim of tb_slot_master_write_ack is
    signal clock          : std_logic := '0';
    signal reset          : std_logic := '1';
    signal ba             : std_logic := '1';
    signal vic_cycle      : std_logic := '0';
    signal phi2_recovered : std_logic := '0';
    signal dma_data_out   : std_logic := '0';
    signal phi2_tick      : std_logic := '0';
    signal prepare_dma    : std_logic := '0';
    signal sample_addr    : std_logic := '0';
    signal data_in        : std_logic_vector(7 downto 0) := X"A5";
    signal jiffy_critical : std_logic := '0';
    signal wr_tail        : std_logic_vector(4 downto 0) := "00000";
    signal rwn_out        : std_logic;
    signal rwn_tri        : std_logic;
    signal address_out    : std_logic_vector(15 downto 0);
    signal address_tri_h  : std_logic;
    signal address_tri_l  : std_logic;
    signal data_tri       : std_logic;
    signal dma_req        : t_dma_req := c_dma_req_init;
    signal dma_resp       : t_dma_resp;
    signal dma_busy       : std_logic;
begin
    clock <= not clock after 8 ns;

    i_dut: entity work.slot_master_v4
        generic map (g_start_in_stopped_state => true)
        port map (
            clock => clock, reset => reset, DMAn => open, BA => ba,
            RWn_in => '1', RWn_out => rwn_out, RWn_tri => rwn_tri,
            ADDRESS_out => address_out, ADDRESS_tri_h => address_tri_h,
            ADDRESS_tri_l => address_tri_l, DATA_in => data_in, DATA_out => open,
            DATA_tri => data_tri, vic_cycle => vic_cycle,
            dma_data_out => dma_data_out, ba_writes => '0',
            phi2_recovered => phi2_recovered, phi2_tick => phi2_tick,
            prepare_dma => prepare_dma, do_sample_addr => sample_addr,
            do_io_event => '0', reu_dma_n => '1', cmd_if_freeze => '0',
            refresh_due => '0', jiffy_critical => jiffy_critical,
            wr_tail => wr_tail, exrom_assert => open,
            game_arm => open, game_hold => open, dma_req => dma_req,
            dma_resp => dma_resp, stop_cond => "10", c64_stop => '1',
            c64_stopped => open, dma_io_active => open,
            dma_busy => dma_busy);

    process
        procedure step is
        begin
            wait until rising_edge(clock);
            wait for 1 ns;
        end procedure;
    begin
        step;
        reset <= '0';
        step;

        -- C64 address predrive may put the address on the slot in late PHI1,
        -- but it must not drive R/W or data until PHI2. Driving a write during
        -- PHI1 overlaps VIC/DRAM ownership and corrupts physical RAM.
        wr_tail <= "10100";
        dma_req.request <= '1';
        dma_req.read_writen <= '0';
        dma_req.address <= X"1B05";
        dma_req.data <= X"A9";
        prepare_dma <= '1';
        step;
        prepare_dma <= '0';
        step;
        assert address_tri_h = '1' and address_tri_l = '1' and
               address_out = X"1B05"
            report "C64 address was not presented during the predrive window"
            severity failure;
        assert rwn_tri = '0' and data_tri = '0'
            report "C64 predrive drove a write during the VIC/PHI1 window"
            severity failure;

        phi2_recovered <= '1';
        dma_data_out <= '1';
        sample_addr <= '1';
        step;
        assert rwn_tri = '1' and rwn_out = '0' and data_tri = '1'
            report "predriven write did not start in the PHI2 CPU window"
            severity failure;
        dma_req.request <= '0';
        sample_addr <= '0';
        phi2_recovered <= '0';
        dma_data_out <= '0';
        step;
        step;
        wr_tail <= "00000";

        -- Capture a write while the VIC owns the next bus phase. rack must
        -- remain low because write owners treat it as transaction completion.
        dma_req.request <= '1';
        dma_req.read_writen <= '0';
        dma_req.io_cycle <= '1';
        dma_req.address <= X"DD00";
        dma_req.data <= X"20";
        vic_cycle <= '1';
        prepare_dma <= '1';
        step;
        prepare_dma <= '0';
        assert dma_resp.rack = '0' and dma_busy = '1'
            report "write acknowledged at capture before a usable bus phase"
            severity failure;

        phi2_recovered <= '1';
        sample_addr <= '1';
        step;
        assert dma_resp.rack = '0'
            report "VIC-blocked write acknowledged before physical start"
            severity failure;

        -- The first usable CPU phase starts the write and produces exactly
        -- the rack pulse its owner is waiting for.
        vic_cycle <= '0';
        step;
        assert dma_resp.rack = '1'
            report "write was not acknowledged when its physical cycle started"
            severity failure;
        dma_req.request <= '0';
        sample_addr <= '0';
        step;
        assert dma_resp.rack = '0'
            report "write rack was not a one-clock pulse" severity failure;

        phi2_recovered <= '0';
        step;
        step;

        -- Reads retain the established early-rack/dack protocol.
        dma_req.request <= '1';
        dma_req.read_writen <= '1';
        jiffy_critical <= '1';
        prepare_dma <= '1';
        step;
        assert dma_resp.rack = '1'
            report "read request no longer racks at capture" severity failure;

        -- During a critical C128 Jiffy $DD00 read, preserve the value that
        -- was stable earlier in PHI2 even if the IEC lines release just before
        -- the normal late sample. Four late clocks make the established tap
        -- observe C0, while the functional 64 ns-early tap still returns 3C.
        dma_req.request <= '0';
        prepare_dma <= '0';
        phi2_recovered <= '1';
        sample_addr <= '1';
        data_in <= X"3C";
        step;
        sample_addr <= '0';
        -- Prime the sample history before the lines change.
        for i in 1 to 9 loop
            step;
        end loop;
        data_in <= X"C0";
        for i in 1 to 4 loop
            step;
        end loop;
        phi2_recovered <= '0';
        step;
        assert dma_resp.dack = '1' and dma_resp.data = X"3C"
            report "critical Jiffy read did not use the earlier bus sample"
            severity failure;

        -- A separate unqualified read must retain the established late sample
        -- used by all ordinary bus reads.
        jiffy_critical <= '0';
        step;
        dma_req.request <= '1';
        prepare_dma <= '1';
        step;
        assert dma_resp.rack = '1'
            report "ordinary read request did not rack" severity failure;
        dma_req.request <= '0';
        prepare_dma <= '0';
        phi2_recovered <= '1';
        sample_addr <= '1';
        data_in <= X"3C";
        step;
        sample_addr <= '0';
        for i in 1 to 8 loop
            step;
        end loop;
        data_in <= X"C0";
        for i in 1 to 4 loop
            step;
        end loop;
        phi2_recovered <= '0';
        step;
        assert dma_resp.dack = '1' and dma_resp.data = X"C0"
            report "ordinary read no longer uses the established sample"
            severity failure;

        report "tb_slot_master_write_ack PASS" severity note;
        stop;
    end process;
end architecture;

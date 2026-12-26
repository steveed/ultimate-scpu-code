library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.dma_bus_pkg.all;

entity slot_master_v4 is
generic (
    -- Clock-dependent choices; the defaults are the measured ones for a
    -- 62.5 MHz clock (16 ns) with a 125 MHz clock_2x, which the times quoted
    -- in this file assume.
    g_post_hold                 : natural := 8;     -- clocks, 128 ns
    g_tap_c64_io                : natural := 3;     -- clocks before the end of
    g_tap_jiffy                 : natural := 5;     -- the cycle, plus one
    g_rwn_first_tap             : natural := 1;     -- c64_rwn_delay = "00"
    g_start_in_stopped_state    : boolean := false );
port (
    clock           : in  std_logic;
    -- Phase-locked 125 MHz clock. Its falling edges provide 4 ns-offset,
    -- 8 ns-spaced points for the C64 address-to-R/W start-time sweep.
    clock_2x        : in  std_logic := '0';
    reset           : in  std_logic;

    -- Cartridge pins
    DMAn            : out std_logic := '1';
    BA              : in  std_logic := '0';
    RWn_in          : in  std_logic;
    RWn_out         : out std_logic;
    RWn_tri         : out std_logic;
    C64_RWn_clamp   : out std_logic;
    
    ADDRESS_out     : out std_logic_vector(15 downto 0);
    ADDRESS_tri_h   : out std_logic;
    ADDRESS_tri_l   : out std_logic;
    
    DATA_in         : in  std_logic_vector(7 downto 0);
    DATA_out        : out std_logic_vector(7 downto 0) := (others => '1');
    DATA_tri        : out std_logic;

    -- timing inputs
    vic_cycle       : in  std_logic;
    dma_data_out    : in  std_logic;
    -- '1' requires BA on writes too. See check_dma.
    ba_writes       : in  std_logic := '0';
    phi2_recovered  : in  std_logic;
    phi2_tick       : in  std_logic;
    prepare_dma     : in  std_logic;
    do_sample_addr  : in  std_logic;
    do_io_event     : in  std_logic;
    reu_dma_n       : in  std_logic := '1';
    cmd_if_freeze   : in  std_logic := '0';
    -- High when the SCPU /DMA refresh release is overdue. This only blocks
    -- accepting a NEW DMA request; cycles already in flight are never cut
    -- short, preserving the VDC/DMA hang fix.
    refresh_due     : in  std_logic := '0';
    -- CMD's JiffyDOS receive loops sample two IEC bits per $DD00 read. The
    -- final pair ends close enough to PHI2 fall that the normal late sample
    -- can see released lines instead of data. Select the earlier settled tap
    -- only inside a concrete bounded byte recognized by jiffy_timing_guard.
    jiffy_critical  : in  std_logic := '0';
    -- C64 VIC/CIA code commonly turns the bus directly from an I/O write into
    -- an I/O read. On hardware the normal late tap can then retain the write
    -- data. Enable the measured C64 sample points; the $D011 feedback path is
    -- selected separately below. Physical qualification leaves C128 timing
    -- unchanged.
    c64_io_early_read : in std_logic := '0';
    -- Diagnostic-only selector for the dedicated C64 $D011 response tap.
    -- Production ties this to the hardware-proven point after the sweep.
    c64_d011_read_tap : in std_logic_vector(2 downto 0) := "010";
    -- Diagnostic C64 write-data launch selector. Zero preserves the legacy
    -- dma_data_out point; 1-4 select 16/32/48/64 ns after drive_act.
    c64_write_delay : in std_logic_vector(2 downto 0) := "000";
    -- Diagnostic C64 address-to-R/W setup selector. The four same-fit points
    -- start R/W 20/28/36/44 ns after drive_act, respectively.
    c64_rwn_delay   : in std_logic_vector(1 downto 0) := "00";
    -- Post-cycle hold override, from AUX bits 7..3. Bit 4 here enables it,
    -- bits 3..0 are the length in clocks. Left at zero the constant below
    -- applies, so this cannot change behaviour unless firmware asks it to.
    wr_tail         : in  std_logic_vector(4 downto 0) := "00000";
    exrom_assert    : out std_logic;
    game_arm        : out std_logic;
    game_hold       : out std_logic;
        
    -- request from the memory controller to do a cycle on the cart bus
    dma_req         : in  t_dma_req;
    dma_resp        : out t_dma_resp;

    -- system control
    stop_cond       : in  std_logic_vector(1 downto 0);
    c64_stop        : in  std_logic; -- condition to start looking for a stop moment
    c64_stopped     : out std_logic;  -- indicates that stopping has succeeded
    -- Latched decode intent for the physical DMA cycle currently in flight.
    dma_io_active   : out std_logic;
    -- Captured, data-ready C64 VIC $D011 write waiting for or occupying its
    -- physical CPU phase. This becomes valid during PHI2-low, before drive_act,
    -- so the top-level raw-PHI2 scheduler can establish deterministic setup.
    c64_d011_write_pending : out std_logic := '0';
    -- High from the moment a DMA cycle is claimed until it completes.
    -- /DMA must NOT be released while this is high: the pin pulls the
    -- 8502's AEC and RDY, and check_dma below only accepts a read when
    -- AEC/BA present a valid window. Perturbing that mid-cycle means the
    -- sample point never arrives and the master waits forever.
    dma_busy        : out std_logic );

end slot_master_v4;    

architecture gideon of slot_master_v4 is
    signal dma_n_i      : std_logic := '1';
    type t_byte_array is array(natural range <>) of std_logic_vector(7 downto 0);
    signal data_d       : t_byte_array(0 to 5);
    signal addr_out     : std_logic_vector(15 downto 0) := (others => '1');
    signal drive_ah     : std_logic;
    signal drive_al     : std_logic;

    constant c_post_hold     : natural := g_post_hold; -- C128 mode
    signal hold_reload   : natural range 0 to 15;
    signal addr_lead     : unsigned(1 downto 0);
    signal addr_early    : std_logic := '0';
    signal addr_drive    : std_logic;
    signal drive_act    : std_logic;
    signal hold_cnt     : natural range 0 to 15 := 0;
    signal addr_held    : std_logic_vector(15 downto 0) := (others => '1');
    signal rwn_held     : std_logic := '1';
    signal dma_ack_i    : std_logic;
    signal rwn_out_i    : std_logic;
    signal c64_rwn_clamp_i : std_logic := '1';
    signal c64_rwn_start_i : std_logic := '1';
    signal c64_rwn_value_i : std_logic := '1';
    signal reu_active   : std_logic;
    signal cmd_if_active: std_logic;
    constant match_ptrn : std_logic_vector(1 downto 0) := "01"; -- read from left to right
    signal rwn_hist     : std_logic_vector(3 downto 0);
    signal ba_count     : integer range 0 to 15;
    signal c64_stopped_i: std_logic;
    signal dma_io_i      : std_logic := '0';
    
    attribute keep : string;
    attribute keep of rwn_hist : signal is "true";

    type   t_state is (idle, stopped, check_dma, do_dma );
    signal state     : t_state;
    
    signal dma_rack     : std_logic;
    signal early_read_i : std_logic := '0';
    signal c64_io_read_i : std_logic := '0';
    signal c64_d011_read_i : std_logic := '0';
    signal c64_d011_write_pending_i : std_logic := '0';
    signal read_bus_ready : std_logic := '0';
    signal read_data_i  : std_logic_vector(7 downto 0) := (others => '0');
    signal c64_write_pipe : std_logic_vector(3 downto 0) := (others => '0');
    signal c64_write_half_pipe : std_logic_vector(4 downto 0) := (others => '0');
    signal c64_write_start : std_logic := '0';
    signal c64_rwn_write_pipe : std_logic_vector(4 downto 0) := (others => '0');
begin
    -- A read may use the physical slot only while BA says the CPU owns it.
    -- Hardware sweeps of zero through three post-release cycles did not alter
    -- the bad $D011 values; added release delay only damaged raster software.
    read_bus_ready <= BA;
    process(clock)
        variable stop : boolean;
    begin
        if rising_edge(clock) then
            data_d(0) <= DATA_in;
            data_d(1 to 5) <= data_d(0 to 4);
            dma_rack  <= '0';

            -- consecutive write counter (match counter)
            if do_sample_addr='1' and phi2_recovered='1' then -- count CPU cycles only (sample might become true for VIC cycles)
                -- the following statement detects a bad line. VIC wants bus. We just wait in line until VIC is done,
                -- by pulling DMA low halfway the bad line. This is the safest method.
                if BA='0' then
                    if ba_count /= 15 then
                        ba_count <= ba_count + 1;
                    end if;
                else
                    ba_count <= 0;
                end if;

                -- the following statement detects a rw/n pattern, that indicates that it's safe to pull dma low
                rwn_hist <= rwn_hist(rwn_hist'high-1 downto 0) & RWn_in;
            end if;            

            case stop_cond is
                when "00"   => stop := (ba_count = 14);
                when "01"   => stop := (rwn_hist(match_ptrn'range) = match_ptrn);
                when others => stop := true;
            end case;

            case state is
            when idle =>
                dma_ack_i <= dma_req.request and dma_req.read_writen; -- do not serve DMA requests when machine is not stopped
                dma_rack  <= dma_req.request;
                c64_d011_write_pending_i <= '0';
                
                if reu_dma_n='0' then
                    reu_active <= '1';
                    dma_n_i <= '0';
                    state <= stopped;
                elsif cmd_if_freeze='1' then
                    cmd_if_active <= '1';
                    dma_n_i <= '0';
                    state <= stopped;
                elsif c64_stop='1' and do_io_event='1' then
                    if stop then
                        dma_n_i <= '0';
                        state <= stopped;
                        c64_stopped_i <= '1';
                    end if;
                end if;
                
            when stopped =>
                dma_ack_i <= '0';
                rwn_out_i <= '1';
                addr_out <= X"FFFF"; --(15 downto 14) <= "00"; -- always in a safe area
                -- is the dma request active and are we at the right time?
                if dma_req.request='1' and dma_ack_i='0' and
                   prepare_dma='1' and refresh_due='0'
                then
                    -- A read may acknowledge request capture here because its
                    -- owner still waits for dack. A write has no dack, so rack
                    -- is its completion signal. Do not claim that completion
                    -- until check_dma finds a bus phase in which the write can
                    -- actually start; otherwise the CPU runs ahead while a
                    -- VIC/BA delay leaves the physical write queued.
                    if dma_req.read_writen = '1' then
                        dma_rack <= '1';
                    end if;
                    DATA_out  <= dma_req.data;
                    addr_out  <= std_logic_vector(dma_req.address);
                    rwn_out_i <= dma_req.read_writen;
                    dma_io_i  <= dma_req.io_cycle;
                    if c64_io_early_read = '1' and
                       dma_req.read_writen = '0' and
                       dma_req.io_cycle = '1' and
                       dma_req.address = X"D011"
                    then
                        -- One source-clock pulse is long enough for the 250
                        -- MHz synchronizer and removes the state/address
                        -- decode from its four-nanosecond input path.
                        c64_d011_write_pending_i <= '1';
                    else
                        c64_d011_write_pending_i <= '0';
                    end if;
                    -- Register this decision at request capture. Keeping the
                    -- guard and address comparison off the read-response mux
                    -- avoids lengthening the already marginal CPU data path.
                    if dma_req.read_writen = '1' and dma_req.io_cycle = '1' and
                       c64_io_early_read = '1'
                    then
                        c64_io_read_i <= '1';
                        if dma_req.address = X"D011" then
                            c64_d011_read_i <= '1';
                        else
                            c64_d011_read_i <= '0';
                        end if;
                    else
                        c64_io_read_i <= '0';
                        c64_d011_read_i <= '0';
                    end if;
                    if dma_req.read_writen = '1' and dma_req.io_cycle = '1' and
                       dma_req.address = X"DD00" and jiffy_critical = '1'
                    then
                        early_read_i <= '1';
                    else
                        early_read_i <= '0';
                    end if;
                    state     <= check_dma;
                elsif reu_active='1' and reu_dma_n='1' and do_io_event='1' then
                    dma_n_i  <= '1';
                    reu_active <= '0';
                    state   <= idle;
                elsif cmd_if_active='1' and cmd_if_freeze='0' and do_io_event='1' then
                    dma_n_i  <= '1';
                    cmd_if_active <= '0';
                    state   <= idle;
                elsif c64_stopped_i = '1' and c64_stop = '0' and do_io_event='1' then
                    if stop then
                        c64_stopped_i <= '0';
                        dma_n_i  <= '1';
                        state   <= idle;
                    end if;
                end if;
          
            when check_dma =>
                -- DAMN, THIS TOOK ME LONG!! LOOK AT THE PLA EQUATIONS!!!!!!
                -- FOR READS, THE IO RANGE IS NOT SELECTED WHENEVER BA IS INACTIVE!!!!
                -- MEANING THAT IN THE FIRST 3 CYCLES AFTER BA GOES LOW, WHERE AEC STILL
                -- PULSES HIGH (=VALID CYCLES FOR DMA!!), THE MEMORY MAP IS DIFFERENT
                -- THAN FOR WRITES! IN PARTICULAR: I/O IS NOT SELECTED FOR READS!!
                --
                -- !I_O = (_HIRAM  & _CHAREN  & A15  & A14  & !A13  & 
                --             A12  & BA  & !_AEC  & R__W  & _GAME            <-- BA!? FOR READS NO IO SELECT!
                --             # _HIRAM  & _CHAREN  & A15  & A14  & !A13  & 
                --             A12  & !_AEC  & !R__W  & _GAME                 <-  NO BA: WRITES = IO SELECT
                --             # _LORAM  & _CHAREN  & A15  & A14  & !A13  & 
                --             A12  & BA  & !_AEC  & R__W  & _GAME            <-- BA!? FOR READS NO IO SELECT!
                --             # _LORAM  & _CHAREN  & A15  & A14  & !A13  & 
                --             A12  & !_AEC  & !R__W  & _GAME                 <-  NO BA: WRITES = IO SELECT
                --             # _HIRAM  & _CHAREN  & A15  & A14  & !A13  & 
                --             A12  & BA  & !_AEC  & R__W  & !_EXROM  &       <-- BA!? FOR READS NO IO SELECT!
                --             !_GAME 
                --             # _HIRAM  & _CHAREN  & A15  & A14  & !A13  & 
                --             A12  & !_AEC  & !R__W  & !_EXROM  & !_GAME     <-  NO BA: WRITES = IO SELECT
                --             # _LORAM  & _CHAREN  & A15  & A14  & !A13  & 
                --             A12  & BA  & !_AEC  & R__W  & !_EXROM  &       <-- BA!? FOR READS NO IO SELECT!
                --             !_GAME                                   
                --             # _LORAM  & _CHAREN  & A15  & A14  & !A13  & 
                --             A12  & !_AEC  & !R__W  & !_EXROM  & !_GAME     <-  NO BA: WRITES = IO SELECT
                --             # A15  & A14  & !A13  & A12  & BA  &           
                --             !_AEC  & R__W  & _EXROM  & !_GAME              <-- BA!? FOR READS NO IO SELECT!
                --             # A15  & A14  & !A13  & A12  & !_AEC  &          
                --             !R__W  & _EXROM  & !_GAME );                   <-  NO BA: WRITES = IO SELECT

                -- The BA rule for WRITES is a C64 assumption.
                --
                -- The equations above are the C64's PLA, where a write selects
                -- I/O without BA. The C128 has a different PLA, and the 8563 is
                -- the one device there whose chip select is clock-gated rather
                -- than decoded from the address alone -- so it is exactly the
                -- device most likely to care whether the VIC has released the
                -- bus. ba_writes makes the stricter rule selectable so it can
                -- be A/B tested from firmware without a recompile.
                if do_sample_addr = '1' and phi2_recovered = '1' and
                    ((rwn_out_i = '1' and read_bus_ready = '1') or
                     (rwn_out_i = '0' and vic_cycle = '0' and
                      (ba_writes = '0' or BA = '1'))) then
                    if rwn_out_i = '0' then
                        -- Writes retire on rack, so this pulse is deliberately
                        -- aligned with the first usable physical bus phase.
                        dma_rack <= '1';
                    end if;
                    state <= do_dma;
                end if;

            when do_dma =>
                if phi2_recovered='0' then -- end of CPU cycle
                    if rwn_out_i = '1' then
                        -- This process shifts data_d on the same edge. Old
                        -- data_d(1) therefore equals the established new
                        -- data_d(2) response. Critical Jiffy reads use a point
                        -- 64 ns earlier. Hardware proved the earlier point is
                        -- settled while the established point can see either
                        -- drive release during the final Jiffy sample or the
                        -- preceding write byte on a C64 I/O turnaround. Tap 3
                        -- is the proven general C64 I/O point. Metal Dust's
                        -- complete $D011 read/modify/write feedback loop needs
                        -- tap 2; using it for CIA reads corrupts keyboard scan.
                        if c64_d011_read_i = '1' then
                            case c64_d011_read_tap is
                            when "000" => read_data_i <= data_d(0);
                            when "001" => read_data_i <= data_d(1);
                            when "010" => read_data_i <= data_d(2);
                            when "011" => read_data_i <= data_d(3);
                            when "100" => read_data_i <= data_d(4);
                            when others => read_data_i <= data_d(5);
                            end case;
                        elsif c64_io_read_i = '1' then
                            read_data_i <= data_d(g_tap_c64_io);
                        elsif early_read_i = '1' then
                            read_data_i <= data_d(g_tap_jiffy);
                        else
                            read_data_i <= data_d(1);
                        end if;
                    end if;
                    dma_ack_i <= '1';
                    c64_d011_write_pending_i <= '0';
                    state <= stopped;
                end if;

            when others =>
                null;                    

            end case;

            if reset='1' then
                reu_active <= '0';
                cmd_if_active <= '0';
                if g_start_in_stopped_state then
                    state           <= stopped;
                    dma_n_i         <= '0';
                    c64_stopped_i   <= '1';
                else
                    state           <= idle;
                    dma_n_i         <= '1';
                    c64_stopped_i   <= '0';
                end if;
                rwn_out_i       <= '1';
                addr_out        <= (others => '1');
                dma_io_i        <= '0';
                early_read_i    <= '0';
                c64_io_read_i   <= '0';
                c64_d011_read_i <= '0';
                c64_d011_write_pending_i <= '0';
                read_data_i     <= (others => '0');
            end if;
        end if;
    end process;

    -- A pending C64 I/O read must not merely wait for a valid cycle in the
    -- FSM; it must stay off the physical bus as well. Otherwise check_dma
    -- rejects BA-low cycles while the address drivers still perform those
    -- invalid reads on the slot.
    drive_act <= not dma_n_i and phi2_recovered and not vic_cycle and
                 ((rwn_out_i and read_bus_ready) or (not rwn_out_i));

    hold_reload <= 0 when c64_io_early_read = '1' else c_post_hold;
    -- Historical PHI2-low address predrive is disabled. The physical raw-PHI2
    -- gate made a live raw-rise-only A/B possible, but that still reproduced
    -- deterministic neighboring-row corruption. Address ownership therefore
    -- begins only at drive_act; c64_rwn_delay supplies setup inside that owned
    -- window without entering the VIC half-cycle.
    addr_lead   <= "00";
    game_arm    <= '1' when wr_tail(4) = '1' and wr_tail(0) = '1' else '0';
    game_hold   <= '1' when wr_tail(4) = '1' and wr_tail(1) = '1' else '0';
    exrom_assert <= '0';

    p_pre: process(clock)
    begin
        if rising_edge(clock) then
            if state = check_dma and addr_lead /= "00"
               and dma_n_i = '0' and vic_cycle = '0'
               and ((rwn_out_i = '1' and read_bus_ready = '1') or
                    rwn_out_i = '0')
               and phi2_recovered = '0'
            then
                addr_early <= '1';
            else
                addr_early <= '0';
            end if;
            if reset = '1' then
                addr_early <= '0';
            end if;
        end if;
    end process;

    -- Keep the address and R/W asserted for c_post_hold clocks after the cycle
    -- ends, the way the host CPU does. Reloaded while the cycle is live, so the
    -- count only starts at the falling edge.
    p_post_hold: process(clock)
    begin
        if rising_edge(clock) then
            -- Capture the known D011 address with the request while the bus is
            -- still released. The raw-rise path can then use the existing
            -- held-address register without putting the D011 comparator in
            -- the timing-critical pin data path.
            if c64_io_early_read = '1' and state = stopped and
               dma_req.request = '1' and dma_ack_i = '0' and
               prepare_dma = '1' and refresh_due = '0' and
               dma_req.read_writen = '0' and dma_req.io_cycle = '1' and
               dma_req.address = X"D011"
            then
                addr_held <= X"D011";
            elsif drive_act = '1' then
                hold_cnt  <= hold_reload;
                addr_held <= addr_out;
                rwn_held  <= rwn_out_i;
            elsif hold_cnt /= 0 then
                hold_cnt <= hold_cnt - 1;
            end if;

            -- C64 does not retain the C128 whole-bus tail. Raw top-level gates
            -- have already released address and data before this state clears.
            if c64_io_early_read = '1' then
                hold_cnt <= 0;
                rwn_held <= '1';
            end if;

            if reset = '1' then
                hold_cnt <= 0;
                rwn_held <= '1';
            end if;
        end if;
    end process;

    -- Preserve the proven break-before-make release exactly. A queued write
    -- can set rwn_out_i low while PHI2 is still low, so the completed-write
    -- clamp must remain high until recovered PHI2 starts the next CPU phase.
    p_c64_rwn_clamp: process(clock)
    begin
        if rising_edge(clock) then
            if reset = '1' or c64_io_early_read = '0' then
                c64_rwn_clamp_i <= '1';
            elsif phi2_recovered = '1' then
                c64_rwn_clamp_i <= rwn_out_i;
            elsif state = stopped then
                c64_rwn_clamp_i <= '1';
            end if;
        end if;
    end process;

    -- At the next CPU phase, keep R/W high while the address settles, then
    -- lower it at one of four phase-locked points. The 8 ns sweep brackets the
    -- narrow minimum measured between rejected 16 ns coarse points without
    -- changing FPGA placement between trials. This signal is used only while
    -- recovered PHI2 is high; it cannot alter the release sequence above.
    p_c64_rwn_schedule: process(clock_2x)
        variable write_ready : std_logic;
    begin
        if falling_edge(clock_2x) then
            case c64_rwn_delay is
            when "00" => write_ready := c64_rwn_write_pipe(g_rwn_first_tap);     -- +20 ns
            when "01" => write_ready := c64_rwn_write_pipe(g_rwn_first_tap + 1); -- +28 ns
            when "10" => write_ready := c64_rwn_write_pipe(g_rwn_first_tap + 2); -- +36 ns
            when others => write_ready := c64_rwn_write_pipe(g_rwn_first_tap + 3); -- +44 ns
            end case;

            if reset = '1' or c64_io_early_read = '0' or
               phi2_recovered = '0'
            then
                c64_rwn_write_pipe <= (others => '0');
                c64_rwn_start_i <= '1';
            else
                c64_rwn_write_pipe(0) <= drive_act and not rwn_out_i;
                c64_rwn_write_pipe(1) <= c64_rwn_write_pipe(0);
                c64_rwn_write_pipe(2) <= c64_rwn_write_pipe(1);
                c64_rwn_write_pipe(3) <= c64_rwn_write_pipe(2);
                c64_rwn_write_pipe(4) <= c64_rwn_write_pipe(3);

                if rwn_out_i = '0' and write_ready = '1' then
                    c64_rwn_start_i <= '0';
                else
                    c64_rwn_start_i <= '1';
                end if;
            end if;
        end if;
    end process;

    -- Sweep the gap between drive_act (too early on hardware) and the legacy
    -- dma_data_out point (about 80 ns later). PHI2-low clears the pipeline so
    -- no delayed bit can survive into the next VIC-to-CPU turnaround.
    p_c64_write_delay: process(clock)
    begin
        if rising_edge(clock) then
            if reset = '1' or c64_io_early_read = '0' or
               phi2_recovered = '0'
            then
                c64_write_pipe <= (others => '0');
            else
                c64_write_pipe(0) <= drive_act and not rwn_out_i;
                c64_write_pipe(1) <= c64_write_pipe(0);
                c64_write_pipe(2) <= c64_write_pipe(1);
                c64_write_pipe(3) <= c64_write_pipe(2);
            end if;
        end if;
    end process;

    -- Falling-edge taps split the 16 ns system-clock spacing in half. This
    -- brackets the narrow hardware window found between the +64 ns and legacy
    -- launch points without relying on fitter-created combinational delay.
    p_c64_write_half_delay: process(clock)
    begin
        if falling_edge(clock) then
            if reset = '1' or c64_io_early_read = '0' or
               phi2_recovered = '0'
            then
                c64_write_half_pipe <= (others => '0');
            else
                c64_write_half_pipe(0) <= drive_act and not rwn_out_i;
                c64_write_half_pipe(1) <= c64_write_half_pipe(0);
                c64_write_half_pipe(2) <= c64_write_half_pipe(1);
                c64_write_half_pipe(3) <= c64_write_half_pipe(2);
                c64_write_half_pipe(4) <= c64_write_half_pipe(3);
            end if;
        end if;
    end process;

    with c64_write_delay select
        c64_write_start <= dma_data_out       when "000", -- legacy, ~80 ns
                           c64_write_pipe(0)   when "001", -- +16 ns
                           c64_write_pipe(1)   when "010", -- +32 ns
                           c64_write_pipe(2)   when "011", -- +48 ns
                           c64_write_pipe(3)   when "100", -- +64 ns
                           drive_act           when "101", -- measured failure
                           c64_write_half_pipe(3) when "110", -- +56 ns
                           c64_write_half_pipe(4) when "111", -- +72 ns
                           dma_data_out        when others;

    -- In C64 mode the top-level raw-PHI2 LUT owns the physical release and
    -- clamp even after the slot master's active transaction has completed.
    drive_al <= '1' when (drive_act = '1' or hold_cnt /= 0) else '0';
    drive_ah <= drive_al;
    -- The address, and only the address, may go out ahead of the cycle.
    addr_drive <= '1' when (drive_act = '1' or addr_early = '1'
                            or hold_cnt /= 0) else '0';

    c64_stopped   <= c64_stopped_i;
    dma_busy      <= '1' when (state = check_dma or state = do_dma) else '0';
    -- Keep /GAME intent strictly inside the accepted PHI2 CPU phase. The tag
    -- is latched earlier in dma_io_i, but exposing it during the preceding
    -- PHI1 changes the VIC's character-ROM decode in banks 0/2 and visibly
    -- corrupts display fetches during sustained I/O (notably IEC transfers).
    -- Exclude VIC cycles as well: asserting /GAME while the VIC owns the bus
    -- remaps its fetches and produces horizontal display corruption.
    dma_io_active <= dma_io_i when
        (state = check_dma or state = do_dma) and phi2_recovered = '1' and
        vic_cycle = '0' and
        ((rwn_out_i = '1' and read_bus_ready = '1') or rwn_out_i = '0')
        else '0';

    c64_d011_write_pending <= c64_d011_write_pending_i;

    dma_resp.dack <= dma_ack_i and rwn_out_i; -- only data-acknowledge reads
    dma_resp.rack <= dma_rack;
    -- The critical read point is 64 ns earlier than the established one.
    -- Restrict it to Jiffy-critical CIA2 port reads: changing the global sample
    -- would risk every VIC, CIA, VDC and host-RAM read merely to fix a timing
    -- race measured at the final Jiffy data pair.
    dma_resp.data <= read_data_i when dma_ack_i='1' and rwn_out_i='1'
                     else X"00";
    
    -- Hardware rejected zero-delay drive_act launch: it overlaps the end of
    -- the VIC/DRAM turnaround. Select a bounded intermediate point during the
    -- timing sweep. DATA_out itself was captured during prepare_dma and is
    -- already stable. The raw-PHI2 top-level gate still forces immediate
    -- release at the falling edge. C128 retains its established whole-cycle
    -- and post-cycle hold behavior unchanged.
    DATA_tri      <= '1' when ((c64_io_early_read='1' and dma_n_i='0' and
                                phi2_recovered='1' and
                                c64_write_start='1' and vic_cycle='0' and
                                rwn_out_i='0') or
                               (c64_io_early_read='0' and dma_n_i='0' and
                                dma_data_out='1' and vic_cycle='0' and
                                rwn_out_i='0') or
                               (hold_cnt /= 0 and rwn_held='0')) else '0';
                               
    -- During the post-cycle hold the FSM has already returned to 'stopped',
    -- which drives rwn_out_i high and addr_out to $FFFF. Present the captured
    -- values instead, so the cycle stays a write all the way through its tail.
    ADDRESS_out   <= addr_out when (drive_act = '1' or addr_early = '1')
                     else addr_held;
    ADDRESS_tri_h <= addr_drive;
    ADDRESS_tri_l <= addr_drive;
    RWn_tri       <= drive_al;
    -- Expose the scheduled value in C64 mode so the final pin LUT cannot see
    -- the request's low direction before the selected address-setup point.
    -- C128 retains its established active-cycle and post-cycle value mux.
    c64_rwn_value_i <= c64_rwn_start_i when phi2_recovered = '1' else
                       c64_rwn_clamp_i;
    RWn_out       <= c64_rwn_value_i when c64_io_early_read = '1' else
                     rwn_out_i when drive_act = '1' else
                     rwn_held when hold_cnt /= 0 else
                     '1';
    C64_RWn_clamp <= c64_rwn_value_i;
    DMAn          <= dma_n_i;

end gideon;

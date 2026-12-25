library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.mem_bus_pkg.all;
use work.dma_bus_pkg.all;

entity scpu128_core is
generic (
    -- System clock. Every interval below that is meant as a time follows it.
    g_clock_hz       : natural := 62_500_000;
    -- Decode an access from a registered copy of the 65816's address, data and
    -- strobes instead of directly. This costs every access except a correctly
    -- predicted fetch one clock, and lets slower FPGAs meet timing.
    g_register_access : boolean := false;
    g_rom_base       : std_logic_vector(27 downto 0) := X"0F00000";
    g_ram_base       : std_logic_vector(27 downto 0) := X"3000000";
    g_c64_char_base  : std_logic_vector(27 downto 0) := X"2FA0000";
    g_c128_ram0_base : std_logic_vector(27 downto 0) := X"2FB0000";
    g_c128_rom_base  : std_logic_vector(27 downto 0) := X"2FC0000";
    g_c64_rom_base   : std_logic_vector(27 downto 0) := X"2FD0000";
    g_c128_ram1_base : std_logic_vector(27 downto 0) := X"2FE0000";
    g_vdc_base       : std_logic_vector(27 downto 0) := X"2FF0000";
    g_mem_tag        : std_logic_vector(7 downto 0) := X"5C";
    g_md_trace_test  : boolean := false );
port (
    clock       : in  std_logic;
    reset       : in  std_logic;

    enable      : in  std_logic;
    soft_reset  : in  std_logic;
    host_owned  : in  std_logic;
    irq_n       : in  std_logic;
    -- '1' disables host write mirroring (see mirror_window).
    mirror_off  : in  std_logic := '0';
    -- MMU-WRITE PACING. The real SuperCPU 128 runs its MMU register writes
    -- as 1 MHz host cycles; ours update an internal model in one clock, so
    -- C128 mode (BASIC 7 bank-switches constantly) ran faster than the real
    -- card. Hold RDY for this many clocks after each such write. Firmware
    -- sets it (FW_AUX_CTRL bits 15..8); 0 = no pacing. C64 mode has none.
    mmu_stall   : in  std_logic_vector(7 downto 0) := (others => '0');
    -- The PHYSICAL machine is in C64 mode with its port parked all-RAM, so a
    -- plain cycle already reaches the RAM under $D000-$DFFF and the bank-out
    -- sequence below is neither needed nor wanted: it would cost three slot
    -- cycles per byte (measured: smeared bitmap text and partial bands in
    -- fast drawing) and scribble host RAM at $FF00, which is ordinary memory
    -- in C64 mode. Firmware sets this only after the mode sync succeeds.
    host_c64    : in  std_logic := '0';
    -- Real $D505 bit 7 -- the 40/80 column key -- sampled from the physical MMU
    -- by firmware. Without it the shadow CPU never learns the key was pressed
    -- and stays in 40-column mode forever, so it never writes the VDC at all.
    col80       : in  std_logic := '1';
    -- Echo SuperCPU-register writes onto the expansion bus. See cart_slot_pkg.
    reg_echo    : in  std_logic := '0';
    nmi_n       : in  std_logic;

    mem_req     : out t_mem_req_32 := c_mem_req_32_init;
    mem_resp    : in  t_mem_resp_32;

    dma_req     : out t_dma_req := c_dma_req_init;
    dma_resp    : in  t_dma_resp := c_dma_resp_init;

    -- Raw c64_stopped from the slot bus master. While this is '0' the master
    -- fakes rack/dack with stale bus data, so no DMA request may be left
    -- outstanding across it.
    c128_stopped : in std_logic := '1';

    -- One-clock pulse per PHI2 period, used to time the VDC recovery gap.
    phi2_tick    : in std_logic := '0';
    -- One-clock pulse at the PHI2 FALLING edge. Slow mode clocks on
    -- this so an I/O read dispatches in its own period -- see cpu_ce.
    phi2_fall    : in std_logic := '0';
    -- Physical VIC bus availability. In host-speed mode a real 65xx read is
    -- held while BA is low; writes complete because RDY does not stop them.
    ba           : in std_logic := '1';
    -- '1' = follow the ROM's $D072/$D073 requests; '0' = watchdog.
    trust_rom    : in std_logic := '0';
    -- Asserted by the bounded $D030/$DD00 JiffyDOS timing guard.
    jiffy_slow   : in std_logic := '0';
    -- Holds posted host-RAM mirrors during only the cycle-counted byte.
    jiffy_critical : in std_logic := '0';

    running     : out std_logic;
    heartbeat   : out std_logic;
    halted      : out std_logic;
    -- Qualified early intent for the slow C64-mode DEC/INC $D011 VSP
    -- primitive. The refresh interlock uses this before the DMA request exists.
    c64_slow_d011_rmw_intent : out std_logic := '0';
    -- Single-period look-ahead for an absolute read that will reach physical
    -- C64 I/O. This is asserted before the DMA request exists.
    c64_slow_io_read_intent : out std_logic := '0';
    -- Passive scheduler diagnostics. A pulse means a host-locked slow CPU
    -- opportunity was rejected by implementation readiness or by VIC BA.
    c64_slow_cpu_step : out std_logic := '0';
    c64_slow_rdy_block : out std_logic := '0';
    c64_slow_ba_block  : out std_logic := '0';
    debug_addr  : out std_logic_vector(23 downto 0);
    debug_sp    : out std_logic_vector(15 downto 0);
    -- What SignalTap would show; for boards without it. May be left open.
    trace_out       : out std_logic_vector(127 downto 0);
    debug_opfetch : out std_logic;
    debug_din   : out std_logic_vector(7 downto 0);
    debug_dout  : out std_logic_vector(7 downto 0);
    debug_flags : out std_logic_vector(7 downto 0);
    debug_reset_vector_l : out std_logic_vector(7 downto 0);
    debug_reset_vector_h : out std_logic_vector(7 downto 0);
    debug_first0_l : out std_logic_vector(7 downto 0);
    debug_first0_h : out std_logic_vector(7 downto 0);
    debug_first0_data : out std_logic_vector(7 downto 0);
    debug_first1_l : out std_logic_vector(7 downto 0);
    debug_first1_h : out std_logic_vector(7 downto 0);
    debug_first1_data : out std_logic_vector(7 downto 0);
    debug_read_count : out std_logic_vector(7 downto 0);
    debug_extra : out std_logic_vector(7 downto 0);
    -- Sticky first-bad-$FF48 snapshot, sixteen bytes exposed by the bridge at
    -- selectors $F6-$FD and $E8-$EF. This is observation only and never gates
    -- the CPU.
    debug_fetch_snapshot : out std_logic_vector(127 downto 0) := (others => '0');

    -- VDC DIRTY-PAGE BITMAP. dirty_group selects one of sixteen 4K groups;
    -- dirty_lo/dirty_hi report its sixteen 256-byte page bits.
    --
    -- This exists because firmware was rediscovering the same information by
    -- COMPARING ALL 4096 BYTES every pass, and that scan measured 700 ms per
    -- second on hardware. The Nios II/e has no instruction cache, so every
    -- instruction of that loop is itself an SDRAM fetch, at the LOWEST
    -- arbiter priority, against a shadow CPU that now takes every cycle it
    -- wants. Reading two bytes instead of 4096 removes roughly 256x the loop
    -- iterations, which is the actual cost.
    --
    -- dirty_latch is a one-cycle pulse: it copies the live bitmap to the
    -- snapshot and clears the live one in the same cycle, with a write landing
    -- that cycle still counted. Firmware reads the snapshot, so a write during
    -- the read is never lost -- it simply appears in the next snapshot.
    -- So firmware can skip VDC hand-offs in C64 mode, where nothing reads the
    -- VDC and every hand-off needlessly freezes the shadow.
    -- SuperCPU switches, from firmware. '1' = on.
    turbo        : in  std_logic := '1';
    jiffy        : in  std_logic := '1';
    c64_mode_out : out std_logic;

    -- High while the shadow is talking to CIA2 ($DDxx), where the IEC serial
    -- lines live, and for ~50 ms after. Firmware MUST NOT hand off to the host
    -- while this is set: a hand-off stops the host and hard clock-gates the
    -- shadow for tens of milliseconds, while an IEC bit window is about 100 us.
    -- Inside a byte the drive does not wait for the listener -- it clocks out
    -- all eight bits and then waits for DATA to be pulled low -- so a blackout
    -- that size loses every remaining edge and both sides deadlock with no
    -- timeout, the drive holding the bus with a steady LED.
    --
    -- That is why LOAD froze whenever anything reached the 80-column screen:
    -- printing SEARCHING and LOADING dirtied a page, a hand-off followed, and
    -- it landed in the transfer.
    iec_active_out : out std_logic;
    -- ROM-requested 1 MHz scope ($D072/$D073 or $D0B2 bit 6). The top-level
    -- Jiffy guard uses this only to recognize the sector-loader handshake.
    rom_slow_active : out std_logic;
    dirty_latch : in  std_logic := '0';
    dirty_group : in  unsigned(3 downto 0) := (others => '0');
    dirty_lo    : out std_logic_vector(7 downto 0);
    dirty_hi    : out std_logic_vector(7 downto 0);
    dirty_busy  : out std_logic;
    dirty_done  : out std_logic;
    -- VDC OPERATION CAPTURE. One 32-bit word per captured VDC operation, in
    -- order, for firmware to replay on the real chip (a scroll is ~25 block
    -- copies instead of 4K bytes). Bits 31:30 = type: 00 data byte
    -- (23:8 address, 7:0 data); 01 block fill / 10 block copy (23:8
    -- destination, 7:0 count, 0 = 256) followed by a second word 11 with
    -- the copy source in 23:8 or the fill value in 7:0.
    vdcq_data   : out std_logic_vector(31 downto 0);
    vdcq_we     : out std_logic;
    -- Performance-counter snapshot interface. A pulse on perf_latch copies
    -- and clears all live counters; perf_select addresses one of the 32
    -- little-endian bytes in the eight-counter snapshot.
    perf_latch        : in  std_logic := '0';
    perf_debug_select : in  unsigned(5 downto 0) := (others => '0');
    perf_debug_data   : out std_logic_vector(7 downto 0);
    -- Explicit coherence pulse for non-CPU writers of shadow DDR.
    fetch_flush       : in  std_logic := '0';
    vdc_debug_select : in  unsigned(5 downto 0) := (others => '0');
    vdc_debug_data   : out std_logic_vector(7 downto 0) );
end entity;

architecture rtl of scpu128_core is
    signal cpu_reset_n : std_logic := '0';
    signal cpu_ce      : std_logic := '0';
    -- Exact 20 MHz C64-mode Turbo cadence: add 20 MHz modulo the system clock,
    -- both in units of 2.5 MHz. The rest of this comment is for 62.5 MHz; at
    -- 50 MHz it is 8 modulo 20, with gaps of two or three clocks (40 ns).
    constant c_turbo_step : natural := 8;
    constant c_turbo_wrap : natural := g_clock_hz / 2_500_000 - c_turbo_step;
    -- Exact 20 MHz C64-mode Turbo cadence from the 62.5 MHz system clock.
    -- Adding 8 modulo 25 emits eight enables every 25 clocks, with gaps of
    -- three or four clocks. The phase runs independently of RDY: if memory is
    -- not ready on an enable, that opportunity is skipped and the CPU waits
    -- for the next fixed-phase enable, as it would behind a free-running
    -- oscillator. C128 mode retains the completion-driven cadence against
    -- which its MMU pacing and real-SuperCPU performance were calibrated.
    --
    -- The P65C816 core's longest measured path is ~20.7 ns. The minimum
    -- 3-clock (48 ns) spacing is therefore comfortably inside the existing
    -- multicycle constraint; no two CPU advances can occur on adjacent system
    -- clocks.
    signal turbo_phase : unsigned(4 downto 0) := (others => '0');
    -- Registered speed select. cpu_ce is a high-fanout clock enable, and
    -- computing this combinationally inside it cost 0.287 ns of setup on the
    -- DDR2 PHY clock and failed timing outright. It changes only when software
    -- writes a speed register, so a cycle of latency costs nothing.
    signal slow_mode   : std_logic := '0';
    -- Free-running ~1 MHz enable, independent of PHI2 and of DMA state.
    signal slow_div    : unsigned(6 downto 0) := (others => '0');
    signal slow_ce     : std_logic := '0';
    -- Registered CE source: PHI2 in slow mode, mode-specific in Turbo mode.
    -- See the comment at cpu_ce for why this must not be inline.
    signal ce_src      : std_logic := '0';
    signal cpu_rdy_in  : std_logic := '0';
    signal cpu_d_in    : std_logic_vector(7 downto 0) := (others => '0');
    -- D_IN as the 65816 sees it: on a fetch-cache hit the byte comes straight
    -- from the cache RAM's output register (stable from the lookup clock on),
    -- so the CPU can sample it one clock after the hit is known and the path
    -- still has two clocks; every other source goes through cpu_d_in and
    -- ready waits one clock for it (rdy_q). Both are 2-cycle in the SDC.
    signal cpu_d_in_mux : std_logic_vector(7 downto 0) := (others => '0');
    -- fetch_bypass = the access in flight is a fetch-cache lookup: set with
    -- the transition into state_fetch_lookup (two clocks before a hit can be
    -- sampled), cleared by a miss and by every other access leaving idle
    -- (two clocks before their data can be sampled, thanks to rdy_q). So the
    -- select is a 2-cycle path into the CPU like the data it steers.
    signal fetch_bypass : std_logic := '0';
    signal rdy_q        : std_logic := '0';
    -- RAM UNDER I/O. A C64 game that puts its bitmap or screen in VIC bank 1
    -- or 3 writes RAM hiding beneath $D000-$DFFF, and the VIC fetches it from
    -- there. Our host C128 is parked with its MMU at CR=$00, so I/O is banked
    -- in and a mirror DMA write to that range lands on the VIC, SID and CIA
    -- registers instead: the picture never arrives AND the chips get hammered
    -- with picture data. Such a write is therefore issued as three cycles --
    -- $FF00=$3F (all RAM), the byte, $FF00=$00 (restore) -- selected by
    -- mirror_post_uio and sequenced by mirror_phase. Colour RAM keeps
    -- io_cycle=1 and I/O banked in, so it still reaches the real colour SRAM.
    signal mirror_post_uio  : std_logic;
    signal mirror_phase     : unsigned(1 downto 0) := "00";
    -- A generic CPU write is in state_req and still owes the cache its
    -- write-update (or, for a relocated page, an invalidation).
    signal fetch_upd_pending : std_logic := '0';
    -- PC-SEQUENTIAL PREFETCH (2-clock hits). At every CPU step the cache
    -- RAMs are read at pred_addr (last program-fetch address + 1) rather
    -- than at cpu_addr, which at that edge is still the old address. If
    -- the access that follows is exactly pred_addr, inside the same 2K
    -- page as the last looked-up fetch (so that fetch's physical tag
    -- applies), valid, and the tag matches, state_idle goes straight to
    -- ready with the bypass: one clock less than the lookup path.
    signal cpu_step         : std_logic := '0';
    signal pred_addr        : unsigned(23 downto 0) := (others => '0');
    signal pred_phys_tag    : unsigned(14 downto 0) := (others => '0');  -- = t_fetch_cache_tag
    signal pred_valid       : std_logic := '0';
    signal pred_page_ok     : std_logic := '0';
    -- What state_idle decodes: see g_register_access.
    signal acc_addr    : std_logic_vector(23 downto 0) := (others => '0');
    signal acc_d_out   : std_logic_vector(7 downto 0) := X"00";
    signal acc_read, acc_write, acc_vpa, acc_vda, acc_vpb, acc_opfetch, acc_we
                       : std_logic := '0';
    signal acc_valid   : std_logic := '0';
    signal pred_read_q      : std_logic := '0';
    signal pred_valid_bit_q : std_logic := '0';
    signal mmu_reloc        : std_logic := '0';
    signal stall_cnt        : unsigned(7 downto 0) := (others => '0');
    signal cpu_d_out   : std_logic_vector(7 downto 0);
    signal cpu_addr    : std_logic_vector(23 downto 0);
    signal cpu_we      : std_logic;
    signal cpu_rdy_out : std_logic;
    signal cpu_vpa     : std_logic;
    signal cpu_vda     : std_logic;
    signal cpu_mlb     : std_logic;
    signal cpu_vpb     : std_logic;
    signal cpu_opfetch : std_logic;
    signal cpu_d011_rmw_active : std_logic := '0';
    signal cpu_abs_read_active : std_logic := '0';
    signal cpu_abs_read_addr   : std_logic_vector(15 downto 0) := X"0000";
    signal c64_slow_cpu_step_q : std_logic := '0';
    signal c64_slow_rdy_block_q : std_logic := '0';
    signal c64_slow_ba_block_q  : std_logic := '0';
    signal cpu_debug_ir : std_logic_vector(7 downto 0);
    signal cpu_debug_pc : std_logic_vector(15 downto 0);
    signal cpu_debug_sp : std_logic_vector(15 downto 0);
    signal cpu_debug_pcload_mode : std_logic_vector(7 downto 0);
    signal cpu_debug_pcload_pc : std_logic_vector(15 downto 0);
    signal cpu_debug_pcload_din : std_logic_vector(7 downto 0);
    signal cpu_debug_pcload_dr : std_logic_vector(7 downto 0);
    signal cpu_debug_prev_pcload_mode : std_logic_vector(7 downto 0);
    signal cpu_debug_prev_pcload_pc : std_logic_vector(15 downto 0);
    signal cpu_debug_prev_pcload_ir : std_logic_vector(7 downto 0);
    signal cpu_debug_prev_pcload_src_pc : std_logic_vector(15 downto 0);
    signal cpu_debug_state : std_logic_vector(3 downto 0);
    signal stp_trace : std_logic_vector(127 downto 0) := (others => '0');
    signal stp_trace_q : std_logic_vector(127 downto 0) := (others => '0');
    signal running_i   : std_logic := '0';
    signal tick_count  : unsigned(31 downto 0) := (others => '0');
    signal mem_req_i   : t_mem_req_32 := c_mem_req_32_init;
    -- NOTE: unlike mem_req_i this is deliberately NOT re-defaulted at the top
    -- of the clocked process; a DMA request must hold until the master racks.
    signal dma_req_i   : t_dma_req := c_dma_req_init;
    -- High from the completion of a VDC cycle until the next PHI2 tick.
    signal vdc_recover : std_logic := '0';
    -- Sticky "have we ever seen one" flags, so a single transient rack/dack is
    -- still visible on a photographed debug row.
    signal seen_rack   : std_logic := '0';
    signal seen_dack   : std_logic := '0';
    signal mem_access  : std_logic := '0';
    signal mem_read    : std_logic := '0';
    signal mem_write   : std_logic := '0';
    type t_mem_state is (state_idle, state_private_wait, state_private_read,
                         state_fetch_lookup,
                         state_req, state_write_complete, state_wait,
                         state_mirror_enqueue_wait,
                         state_read_complete,
                         state_dma_req, state_dma_wait,
                         state_vdc_burst, state_vdc_copy_rd, state_vdc_copy_wait,
                         state_vdc_copy_complete,
                         state_vdc_read, state_vdc_read_wait,
                         state_vdc_read_complete,
                         state_ready);
    type t_perf_counters is array (0 to 10) of unsigned(31 downto 0);
    constant c_perf_total  : natural := 0;
    constant c_perf_ce     : natural := 1;
    constant c_perf_access : natural := 2;
    constant c_perf_req    : natural := 3;
    constant c_perf_dack   : natural := 4;
    constant c_perf_ready  : natural := 5;
    constant c_perf_mirror : natural := 6;
    constant c_perf_idle   : natural := 7;
    constant c_perf_fetch  : natural := 8;
    constant c_perf_hit    : natural := 9;
    -- EXPANSION-BUS DMA, which nothing else here measures. c_perf_dack counts
    -- state_wait, the internal DRAM read state; c_perf_mirror counts the DMA
    -- states only for mirror WRITES. A CPU read of $DD00 waits in
    -- state_dma_req/state_dma_wait and was invisible to every counter, so
    -- "dack is 0.08% of cycles" said nothing about io cost. Caught by codex.
    --   bits 15:0  worst time waiting for request acceptance
    --   bits 31:16 worst time waiting for read completion after acceptance
    -- The MAXIMUM is the point. JiffyDOS samples five times across ~58 us with
    -- no handshake, so one late read corrupts the byte; an average that looks
    -- right says nothing about that.
    constant c_perf_iodma  : natural := 10;
    signal io_dma_timer    : unsigned(15 downto 0) := (others => '0');
    signal io_wait_timer   : unsigned(15 downto 0) := (others => '0');
    signal in_io_dma       : std_logic;

    -- SLOW-MODE CPU ENABLE, DELAYED PAST THE READ COMPLETION PIPELINE.
    --
    -- Measured with tests/scpu64test.prg against VICE, comparing io READS to
    -- io WRITES in the same harness so the loop overhead cancels:
    --     VICE read-write difference 172 ticks; at our 0.938 baseline, 161
    --     ours VIC (23650-21532)-161 = 1957 / 2048 = 0.956 extra clocks/read
    --     ours CIA (23700-21532)-161 = 2007 / 2048 = 0.980 extra clocks/read
    -- Two independent chips, essentially exactly ONE extra host cycle per read.
    --
    -- Why: on dack the FSM does cpu_d_in <= dma_resp.data and goes to
    -- state_ready. rdy_q only rises on the NEXT clock (state_ready spends its
    -- first clock letting cpu_d_in settle). With ce_src = bare phi2_fall, a
    -- read that dacks at or just after a falling edge misses that period's
    -- enable pulse by one clock and the CPU waits a whole further host period.
    -- Moving dispatch to phi2_fall put the REQUEST in the right period; the
    -- COMPLETION still missed that period's enable.
    --
    -- That one microsecond per LDA $DD00 is the JiffyDOS bug: the protocol
    -- samples five times at 15/10/11/11/11 us with no handshake between them,
    -- so the error accumulates and later samples land in the wrong bit window.
    -- Standard serial handshakes every bit and never notices, which is exactly
    -- the measured asymmetry.
    --
    -- prepare_dma fires at phase 23 (368 ns after the falling edge), so the
    -- enable must stay well under that or the address is presented too late to
    -- dispatch in the same period. Four clocks is 64 ns: clear of the read
    -- completion pipeline and still 19 clocks ahead of prepare_dma.
    -- These are clocks and not time, whatever g_clock_hz is: at 50 MHz three,
    -- about as long, cost every read an extra host cycle.
    constant c_slow_ce_delay : natural := 4;
    signal phi2_fall_pipe : std_logic_vector(c_slow_ce_delay - 2 downto 0)
                          := (others => '0');
    type t_c128_mmu_regs is array (0 to 11) of std_logic_vector(7 downto 0);
    constant c_c128_mmu_reset : t_c128_mmu_regs := (
        0 => X"00",
        1 => X"3F",
        2 => X"7F",
        3 => X"01",
        4 => X"41",
        5 => X"BF",
        6 => X"04",
        7 => X"00",
        8 => X"F0",
        9 => X"01",
        10 => X"F0",
        11 => X"20" );
    type t_vdc_regs is array (0 to 36) of std_logic_vector(7 downto 0);
    type t_dirty_scan_state is (dirty_idle, dirty_issue, dirty_wait,
                                dirty_capture, dirty_clear);
    signal mem_state   : t_mem_state := state_idle;
    -- Set when the DRAM write now in flight must also be pushed to the host.
    -- Ordinary RAM mirrors use io_cycle=0; the SuperCPU-v2 colour cache uses
    -- io_cycle=1 so the same byte also reaches physical colour RAM.
    signal pending_mirror : std_logic := '0';
    -- Stays set for the host-DMA portion of a synchronous RAM mirror. This is
    -- instrumentation only; it distinguishes mirror cost from direct I/O DMA.
    signal mirror_dma_active : std_logic := '0';
    -- One posted mirror slot, matching the real-card model closely enough for
    -- this experiment: the CPU no longer waits for the host write unless it
    -- outruns the single slot or reaches a real I/O ordering boundary.
    signal mirror_post_active : std_logic := '0';

    -- POSTED WRITE QUEUE.
    --
    -- Every write the shadow makes into host-visible memory has to reach the
    -- C128 at its own 1 MHz, and with a single pending slot the 65816 stalled
    -- until each one retired. An effect that rewrites a whole bitmap every
    -- frame then only finishes the fraction it has time for: measured on Metal
    -- Dust, whose plasma stopped halfway down the screen with the SHADOW's own
    -- copy zero below that point, so nothing was lost in transit - the writes
    -- were never issued. A real SuperCPU buffers them and keeps executing.
    --
    -- A one-address combiner sits in front of the four-entry FIFO. The C64
    -- KERNAL RAM test writes $55, $AA, then the original value to each byte.
    -- Sending all three values over the 1 MHz host bus makes the VIC display
    -- the transient test patterns long after the accelerated CPU restored its
    -- shadow byte. Consecutive writes to one address therefore replace the
    -- combiner value; the final value enters this ordered FIFO when the next
    -- address arrives. This is the small, hardware-friendly part of the real
    -- SuperCPU's coalescing write buffer that matters for that sequence.
    constant c_mq_depth : natural := 4;
    type t_mq_addr is array (0 to c_mq_depth - 1) of unsigned(15 downto 0);
    type t_mq_data is array (0 to c_mq_depth - 1) of std_logic_vector(7 downto 0);
    signal mq_addr : t_mq_addr := (others => (others => '0'));
    signal mq_data : t_mq_data := (others => X"00");
    signal mq_io   : std_logic_vector(c_mq_depth - 1 downto 0) := (others => '0');
    signal mq_uio  : std_logic_vector(c_mq_depth - 1 downto 0) := (others => '0');
    signal mq_head : unsigned(1 downto 0) := (others => '0');
    signal mq_tail : unsigned(1 downto 0) := (others => '0');
    signal mq_count : unsigned(2 downto 0) := (others => '0');

    signal mirror_combine_valid : std_logic := '0';
    signal mirror_combine_addr  : unsigned(15 downto 0) := (others => '0');
    signal mirror_combine_data  : std_logic_vector(7 downto 0) := X"00";
    signal mirror_combine_io    : std_logic := '0';
    signal mirror_combine_uio   : std_logic := '0';
    -- Just over 8 us at 62.5 MHz. The integrated core measures 6.14 us
    -- between the KERNAL RAM test's writes to one byte, so the shorter
    -- four-microsecond window leaked $55 and $AA before the restore arrived.
    -- An I/O ordering barrier commits immediately; this bound only handles an
    -- isolated final RAM write.
    signal mirror_combine_age   : unsigned(8 downto 0) := (others => '0');
    constant c_mirror_combine_age_max : unsigned(8 downto 0) :=
        to_unsigned(g_clock_hz / 100_000 * 511 / 625, 9);

    signal mirror_post_valid  : std_logic;
    signal mirror_pending_valid : std_logic;
    signal mirror_post_addr   : unsigned(15 downto 0);
    signal mirror_post_data   : std_logic_vector(7 downto 0);
    signal mirror_post_io     : std_logic;
    -- CPU expansion-bus access request, queued behind any posted mirror
    -- write. The request owner below is the ONLY driver of dma_req_i; the
    -- FSM only withdraws the request on completion. Two sources writing
    -- dma_req_i directly is what corrupted host RAM at turbo speed: a CPU
    -- I/O cycle overwrote a pending mirror write (address and data) and
    -- both then saw the one rack.
    signal io_req_valid       : std_logic := '0';
    signal io_req_active      : std_logic := '0';
    signal io_req_rw          : std_logic := '1';
    signal io_req_io          : std_logic := '0';
    signal io_req_addr        : unsigned(15 downto 0) := (others => '0');
    signal io_req_data        : std_logic_vector(7 downto 0) := X"00";
    -- CIA1 keyboard write->read settling. On the real SuperCPU a $DC00
    -- column-select write and the following $DC01 read are separated by a full
    -- host cycle, so the keyboard matrix has settled before the read. Our fast
    -- path reads too soon, so the previous column bleeds in and D reads on G's
    -- column (verified: EXACT bleeds, WAIT/DOUBLE read clean; the real card and
    -- a bare C64 both read clean). After a C64-mode CIA1 ($DCxx) I/O write we
    -- hold the next CIA1 I/O read off for this many core clocks. Only CIA1 is
    -- gated, so VIC, raster, CIA2/JiffyDOS reads are unchanged.
    constant c_cia_settle     : unsigned(9 downto 0) :=
        to_unsigned(g_clock_hz / 100_000 * 64 / 625, 10);
    signal io_settle_cnt      : unsigned(9 downto 0) := (others => '0');
    signal cia_settle_block   : std_logic;
    signal mem_resp_data_q : std_logic_vector(31 downto 0) := (others => '0');
    signal perf_live : t_perf_counters := (others => (others => '0'));
    signal perf_snap : t_perf_counters := (others => (others => '0'));
    -- Direct-mapped translated 32-bit read cache. The index is driven from
    -- state_idle, then the synchronous M9K output is consumed by the existing
    -- state_fetch_lookup state. Valid bits stay in FFs so flushes are single
    -- cycle and deterministic.
    constant c_fetch_cache_lines : natural := 512;
    subtype t_fetch_cache_index is unsigned(8 downto 0);
    subtype t_fetch_cache_tag is unsigned(14 downto 0);
    type t_fetch_cache_data_ram is array (0 to c_fetch_cache_lines - 1)
        of std_logic_vector(31 downto 0);
    type t_fetch_cache_tag_ram is array (0 to c_fetch_cache_lines - 1)
        of t_fetch_cache_tag;
    signal fetch_cache_data_ram : t_fetch_cache_data_ram :=
        (others => (others => '0'));
    signal fetch_cache_tag_ram : t_fetch_cache_tag_ram :=
        (others => (others => '0'));
    signal fetch_cache_valid : std_logic_vector(c_fetch_cache_lines - 1 downto 0) :=
        (others => '0');
    signal fetch_cache_rd_index : t_fetch_cache_index := (others => '0');
    signal fetch_cache_data_q : std_logic_vector(31 downto 0) := (others => '0');
    signal fetch_cache_tag_q : t_fetch_cache_tag := (others => '0');
    signal fetch_cache_lookup_ready : std_logic := '0';
    signal fetch_cache_fill_we : std_logic := '0';
    signal fetch_cache_fill_index : t_fetch_cache_index := (others => '0');
    signal fetch_cache_fill_tag : t_fetch_cache_tag := (others => '0');
    signal fetch_cache_fill_data : std_logic_vector(31 downto 0) := (others => '0');
    signal fetch_valid_flush_req : std_logic := '0';
    signal fetch_valid_inv_req : std_logic := '0';
    signal fetch_valid_inv_index : t_fetch_cache_index := (others => '0');
    signal pending_fetch : std_logic := '0';
    signal fetch_hit_pulse : std_logic := '0';
    signal fetch_mode_q : std_logic := '0';

    attribute ramstyle : string;
    attribute ramstyle of fetch_cache_data_ram : signal is "M9K";
    attribute ramstyle of fetch_cache_tag_ram : signal is "M9K";

    attribute keep : boolean;
    attribute preserve : boolean;
    attribute noprune : boolean;
    -- SIGNALTAP TRACE ATTRIBUTES REMOVED, and this is a timing fix with
    -- evidence behind it rather than intuition.
    --
    -- stp_trace is 128 bits of pure instrumentation: assembled from internal
    -- signals, registered into stp_trace_q, and consumed by NOTHING outside
    -- this file. keep/preserve/noprune were the only reason it survived
    -- optimisation - and report_timing -detail full_path shows the fitter
    -- routing the 65816 address path straight THROUGH stp_trace[4], which is
    -- cpu_vpa, on the way to mem_req_i.address[15].
    --
    -- That path is the critical one: 16.9 ns against a 16 ns budget, of
    -- which 7.6 ns is inside the CPU's own AddrGen adder and muxes and so
    -- not ours to shorten. Debug scaffolding pinned into the remaining
    -- budget is exactly what we can afford to lose.
    --
    -- Restore these three pairs to use SignalTap again.
    --
    -- attribute keep of stp_trace : signal is true;
    -- attribute preserve of stp_trace : signal is true;
    -- attribute noprune of stp_trace : signal is true;
    -- attribute keep of stp_trace_q : signal is true;
    -- attribute preserve of stp_trace_q : signal is true;
    -- attribute noprune of stp_trace_q : signal is true;

    -- VIC bitmap mode, latched from the shadow CPU's own writes to $D011 bit 5.
    -- The matrix relocation below must only apply while bitmap mode is active:
    -- in text mode $1C00 is where BASIC keeps program text, and relocating
    -- those writes would corrupt whatever lives at the destination.
    signal vic_bmm : std_logic := '0';

    -- Writable $D011 bits as last presented to the physical VIC in C64 mode.
    -- The live raster MSB remains a physical read; only the stable control
    -- bits are reconstructed. Hardware captures found coherent $3B in the VIC
    -- while two raster handlers intermittently received $00/$08/$0C in these
    -- bits, disabling DEN and blanking Metal Dust's otherwise-live menu.
    signal c64_vic_d011 : std_logic_vector(6 downto 0) := "0011011";

    signal dbg_wr_1c  : unsigned(7 downto 0) := (others => '0');
    -- C64 $Dxxx WRITE CLASSIFICATION. The half-screen bug comes down to one
    -- question no firmware probe can answer: when the game writes its bitmap
    -- into $D000-$DF3F, does is_io_address() call it RAM or I/O? A RAM write
    -- goes to the shadow's DRAM and the mirror; an I/O write goes out to the
    -- real VIC/SID/CIA and is lost to memory entirely. The shadow's own DRAM
    -- at $D000 reads FF FF FF FE - no picture - while the effective port map
    -- is observed reaching %011 and %100, both of which classify as RAM. The
    -- two facts cannot both be about the same writes, and 1 Hz firmware
    -- sampling cannot correlate them. These count it directly.
    -- WHAT THE PORT ACTUALLY WAS WHEN THE WRITE HAPPENED. A bit per
    -- port_map value, ORed in at the write itself, so there is no sampling
    -- window to miss: dbg_map_d over bank-0 $Dxxx writes, dbg_map_any over
    -- every bank-0 write, both C64 mode only. The firmware accumulators
    -- that asked this question read the DRAM copy of $01 about once a
    -- second, and a loader banks I/O out, stores, and banks back in within
    -- microseconds - a window 1 Hz sampling never lands in. These cannot
    -- miss it.
    --   bit 3 (%011) or bit 4 (%100) set in dbg_map_d -> the shadow DID
    --      have I/O banked out for some $Dxxx writes, so port_map tracks
    --      and the classifier is reading it correctly
    --   set in dbg_map_any but NOT in dbg_map_d -> it banks out, but never
    --      while writing $Dxxx: the picture is arriving some other way
    --   never set in either -> port_map never follows the game at all, and
    --      the $01 tracking is the bug
    -- HOW MANY $Dxxx WRITES ACTUALLY HAPPEN WITH I/O BANKED OUT.
    --
    -- The sticky dbg_map_d mask below shows %100 occurring, but a mask says
    -- "at least once", not "the 4096 bitmap stores". Codex reads it as a
    -- handful of unrelated writes; I read it as the bitmap. The mask cannot
    -- tell us apart, and an 8-bit counter cannot either - Mario's unpack is
    -- exactly 16 wraps, which is how R00 fooled me.
    --
    -- So: 16 bits, saturating rather than wrapping, counting bank-0 $Dxxx
    -- writes whose port_map has I/O banked OUT (%011 or %100 - CHAREN low,
    -- or both ROM lines low). Read as U:hi:lo.
    --   ~4096 or pinned at FFFF -> the bitmap took the RAM path, port_map
    --      tracked $34, and the loss is downstream in physical delivery
    --   a handful                -> those %100 writes were something else and
    --      the bitmap really did go out as I/O; the classifier is upstream
    signal dbg_uio_cnt : unsigned(15 downto 0) := (others => '0');
    signal dbg_map_d   : std_logic_vector(7 downto 0) := (others => '0');
    signal dbg_map_any : std_logic_vector(7 downto 0) := (others => '0');
    signal dbg_d_ram : unsigned(7 downto 0) := (others => '0');
    signal dbg_d_io  : unsigned(7 downto 0) := (others => '0');
    signal dbg_mir_1c : unsigned(7 downto 0) := (others => '0');

    signal dbg_mir_20 : unsigned(7 downto 0) := (others => '0');

    -- One-shot receive-to-payload observer. Previous instrumentation kept
    -- overwriting $1C01 while BASIC relinked the program, so it compared a
    -- late pointer rewrite with an unrelated serial byte. Capture only the
    -- first bank-$00 $1C01 write after a protected Jiffy byte, together with
    -- the latest reconstructed byte stored in the receiver's $A4 workspace.
    -- Decode the registered pending request, not the live CPU address: the
    -- latter is the design's critical combinational cone.
    signal dbg_jiffy_seen    : std_logic := '0';
    signal dbg_jiffy_a4      : std_logic_vector(7 downto 0) := (others => '0');
    signal dbg_payload_seen  : std_logic := '0';
    signal dbg_payload_data  : std_logic_vector(7 downto 0) := (others => '0');
    signal dbg_payload_a4    : std_logic_vector(7 downto 0) := (others => '0');

    constant c_matrix_relocation : boolean := false;

    signal pending_addr : unsigned(25 downto 0) := (others => '0');
    signal pending_cpu_addr : std_logic_vector(23 downto 0) := (others => '0');
    signal pending_low  : unsigned(1 downto 0) := (others => '0');
    signal pending_read : std_logic := '1';
    signal pending_wdata : std_logic_vector(7 downto 0) := X"00";
    signal pending_dma_io : std_logic := '0';
    signal pending_vpa  : std_logic := '0';
    signal pending_opfetch : std_logic := '0';
    signal raster_counter : unsigned(8 downto 0) := (others => '0');
    signal cia1_timer_div : unsigned(20 downto 0) := (others => '0');
    signal cia1_serial_div : unsigned(11 downto 0) := (others => '0');
    signal cia1_serial_pending : std_logic := '0';
    signal cia1_icr_flags : std_logic_vector(4 downto 0) := (others => '0');
    signal cia1_icr_mask  : std_logic_vector(4 downto 0) := (others => '0');
    signal cia1_cra       : std_logic_vector(7 downto 0) := X"00";
    signal vic_irq_flags  : std_logic_vector(3 downto 0) := (others => '0');
    signal vic_irq_mask   : std_logic_vector(3 downto 0) := (others => '0');
    signal cpu_irq_n      : std_logic := '1';
    signal dbg_irq_meta   : std_logic := '1';
    signal dbg_irq_sync   : std_logic := '1';
    signal dbg_irq_prev   : std_logic := '1';
    signal dbg_vpb_prev   : std_logic := '1';
    signal dbg_irq_edges  : unsigned(7 downto 0) := (others => '0');
    signal dbg_irq_vectors : unsigned(7 downto 0) := (others => '0');
    signal dbg_all_vectors : unsigned(6 downto 0) := (others => '0');
    signal dbg_icr_recover : unsigned(7 downto 0) := (others => '0');
    signal dbg_irq_entries : unsigned(7 downto 0) := (others => '0');
    signal dbg_irq_progress : std_logic_vector(7 downto 0) := X"00";
    signal dbg_mq_wait_seen : std_logic := '0';
    signal dbg_bad_fetch_snapshot : std_logic_vector(127 downto 0) :=
        (others => '0');
    signal dbg_bad_fetch_valid : std_logic := '0';
    signal dbg_md_snapshot : std_logic_vector(127 downto 0) :=
        (others => '0');
    signal dbg_md_active : std_logic := '0';
    signal dbg_ff48_source : std_logic_vector(2 downto 0) := "000";
    signal dbg_ff48_source_data : std_logic_vector(7 downto 0) := X"00";
    signal dbg_ff48_phys : unsigned(25 downto 0) := (others => '0');
    signal dbg_ff48_rack_addr : unsigned(25 downto 0) := (others => '0');
    signal dbg_ff48_dack_data : std_logic_vector(31 downto 0) :=
        (others => '0');
    signal dbg_ff48_rack_seen : std_logic := '0';
    signal dbg_ff48_dack_seen : std_logic := '0';
    -- Warm takeover starts from the already-initialized C128 shadow. CMD's
    -- cold-boot overlay is available through $D0B7, but is not active here.
    signal bootmap_enabled : std_logic := '0';
    -- $D07E/$D07F. This does more than gate the SuperCPU registers: it also
    -- selects WHICH $E000-$FFFF image bank $00 sees (see scpu_rom_address).
    -- The physical C128 reaches READY before takeover, where hardware probes
    -- measure this gate closed. The accelerated KERNAL opens it when needed.
    signal hwregs_enabled : std_logic := '0';

    -- 8722 MCR bit 6: the one-way trip to C64 mode.
    --
    -- GO64 reaches it through the KERNAL's C64MODE vector: $FF4D JMPs to
    -- $E24B, which copies "LDA #$F7 / STA $D505 / JMP ($FFFC)" to $0002 and
    -- runs it from common RAM. Holding the Commodore key at reset arrives at
    -- the same vector. The fetch AFTER that write is already the C64 reset
    -- vector, so the map has to change combinationally -- there is no window in
    -- which firmware could copy anything, which is why the shadow ROM is
    -- doubled and this is a wire rather than a 64K copy.
    --
    -- Deliberately NOT stored in c128_mmu_regs(5) bit 6. The C128 reset table
    -- at ROM $E04B is byte-identical to c_c128_mmu_reset and has $D505 = $BF,
    -- bit 6 CLEAR -- so any path reloading that table would silently drop back
    -- into C128 mode. As a separate latch it is unreachable once set, because
    -- the MMU decode is gated off along with it.
    --
    -- Nothing in software clears it. Only a real reset -- slot RSTn, the
    -- firmware's SCPU_FPGA_RESET, or the FPGA reset -- returns to C128 mode,
    -- which is what the machine itself documents.
    signal c64_mode : std_logic := '0';

    -- 8502/6510 on-chip port: $00:0000 (DDR) and $00:0001 (data latch).
    --
    -- Modelled rather than merely mirrored, because in C64 mode the memory map
    -- is decoded FROM it. Both latch in either mode: GO64 writes $E3 then $2F
    -- at $E24D/$E251 while c64_mode is still '0', and the JMP ($FFFC) four
    -- instructions later needs HIRAM = 1 to fetch the vector out of ROM.
    signal cpu_port_ddr  : std_logic_vector(7 downto 0) := X"00";
    signal cpu_port_data : std_logic_vector(7 downto 0) := X"FF";

    -- {CHAREN, HIRAM, LORAM} = latch(i) or not dir(i). A bit configured as an
    -- input reads as 1 to the PLA, which is what lets a cold machine fetch
    -- $FFFC out of ROM before any code has run -- hence "111" at reset.
    --
    -- REGISTERED, not combinational. This feeds scpu_memory_address(), already
    -- the longest combinational cone in the core; recomputing it at write time
    -- costs three flops and takes an OR level out of that path.
    signal port_map : std_logic_vector(2 downto 0) := "111";
    signal sys_1mhz : std_logic := '0';
    signal soft_1mhz : std_logic := '0';
    signal dos_ext : std_logic := '0';
    signal ramlink : std_logic := '0';
    -- Predecoded CPU-ROM vector condition. CMD routes emulation-mode vectors
    -- to its EPROM when any of these four registered modes is active. Keep the
    -- OR outside scpu_memory_address(), the core's critical address cone.
    signal cpu_rom_vectors : std_logic;
    signal optim_reg : std_logic_vector(7 downto 0) := X"C1";
    signal mmu_cr : std_logic_vector(7 downto 0) := X"00";

    -- Is the C128 character ROM currently mapped at $D000-$DFFF? True when
    -- the MMU has I/O banked OUT and HIROM = 00. Precomputed from mmu_cr
    -- rather than decoded inline: mmu_cr only changes on a $FF00 or $D500
    -- write, so this is stable for thousands of cycles, and testing it
    -- inline put three more literals into the 65816 address cone - seed 13
    -- went +0.107 to -0.624 on that alone. A concurrent assignment keeps it
    -- out of the cone without costing a cycle of latency.
    signal charrom_map : std_logic;

    signal c128_mmu_regs : t_c128_mmu_regs := c_c128_mmu_reset;
    signal private_addr : unsigned(8 downto 0) := (others => '0');
    signal private_rdata : std_logic_vector(7 downto 0);
    signal private_wdata : std_logic_vector(7 downto 0) := X"00";
    signal private_en : std_logic := '0';
    signal private_we : std_logic := '0';
    -- SuperRAM allocation pointers, readable at $D27C-$D27F.
    -- Per the CMD SuperRAM manual:
    --   $D27C first available page
    --   $D27D bank containing the first available page
    --   $D27E last available page + 1
    --   $D27F bank containing the last available page + 1
    -- 65816 banks $00/$01 are the SuperCPU's own SRAM images, so user
    -- SuperRAM starts at bank $02. A 16 MB SIMM gives user banks $02-$F5;
    -- $F6-$F7 hold the relocated system portion and are reserved. The last
    -- available page + 1 is therefore page $00 of bank $F6.
    -- All four bytes read zero when no expansion RAM is present, so bank $00
    -- must never be reported as the first available bank.
    constant c_alloc_first_page : std_logic_vector(7 downto 0) := X"00";
    -- 65816 banks $00/$01 are the SuperCPU's own SRAM images. The writable ROM
    -- shadow is DOUBLED so GO64 can be a wire instead of a 64K copy: window
    -- bank $01 carries the C128 composite, window bank $03 the C64 one, and $02
    -- is the gap that keeps the pair exactly one address bit apart. User
    -- Banks $00/$01 are on-board SRAM, so public SuperRAM starts at $02.
    -- Advisory only: this is what $D27D reports, nothing in hardware enforces
    -- it.
    constant c_alloc_first_bank : std_logic_vector(7 downto 0) := X"02";
    constant c_alloc_last_page  : std_logic_vector(7 downto 0) := X"00";
    constant c_alloc_last_bank  : std_logic_vector(7 downto 0) := X"F6";
    signal alloc_first_page : std_logic_vector(7 downto 0) := c_alloc_first_page;
    signal alloc_first_bank : std_logic_vector(7 downto 0) := c_alloc_first_bank;
    signal alloc_last_page  : std_logic_vector(7 downto 0) := c_alloc_last_page;
    signal alloc_last_bank  : std_logic_vector(7 downto 0) := c_alloc_last_bank;
    signal vdc_selected_register : unsigned(5 downto 0) := (others => '0');
    signal vdc_registers : t_vdc_regs := (others => X"00");
    signal vdc_update_address : unsigned(15 downto 0) := (others => '0');
    -- Dirty-page bitmap: live, and the snapshot firmware reads. See the ports.
    -- IEC activity watchdog: reloaded on every CIA2 access, counted down on
    -- phi2_tick (1 MHz), so it holds ~50 ms past the last one -- longer than
    -- the gaps between bytes, short enough that the display resumes promptly.
    -- 19 bits, not 16. At 16 the counter tops out at 65535 us, so the old
    -- 50 ms hold was pinned by the WIDTH rather than chosen -- and a drive
    -- pause longer than that drops the shadow back to ~7.4x mid-transfer.
    signal iec_hold       : unsigned(18 downto 0) := (others => '0');
    signal iec_slow       : std_logic := '0';
    -- Last value written to $DD00, so a write can be judged on whether it
    -- actually moved an IEC output rather than the VIC bank bits beside them.
    signal last_dd00      : std_logic_vector(7 downto 0) := X"FF";
    -- One-cycle record of a $DD00 access, handed to p_iec_watch.
    signal dd00_hit       : std_logic := '0';
    signal dd00_read      : std_logic := '0';
    signal dd00_data      : std_logic_vector(7 downto 0) := X"00";
    signal vdc_dirty_snap : std_logic_vector(15 downto 0) := (others => '0');
    signal dirty_scan_state : t_dirty_scan_state := dirty_idle;
    signal dirty_scan_page  : unsigned(3 downto 0) := (others => '0');
    signal dirty_scan_group : unsigned(3 downto 0) := (others => '0');
    signal dirty_mark_addr  : unsigned(7 downto 0) := (others => '0');
    signal dirty_mark_we    : std_logic := '0';
    signal dirty_mark_q     : std_logic_vector(0 downto 0);
    signal dirty_scan_addr  : unsigned(7 downto 0) := (others => '0');
    signal dirty_scan_q     : std_logic_vector(0 downto 0);
    signal dirty_scan_we    : std_logic := '0';
    signal dirty_scan_we_safe : std_logic;
    signal dirty_done_i     : std_logic := '0';

    -- VDC BLOCK OPERATIONS.
    --
    -- Writing R30 (the byte count) triggers one, and R24 bit 7 chooses which:
    -- clear for FILL, set for COPY with the source in R32/R33. The KERNAL
    -- clears the 80-column screen with a fill and SCROLLS it with a copy, so
    -- neither is optional -- without them the capture buffer only ever receives
    -- individually written characters and everything else stays stale.
    signal vdc_burst_count : unsigned(8 downto 0) := (others => '0');
    signal vdc_burst_addr  : unsigned(15 downto 0) := (others => '0');
    signal vdc_burst_src   : unsigned(15 downto 0) := (others => '0');
    signal vdc_burst_data  : std_logic_vector(7 downto 0) := (others => '0');
    signal vdc_burst_copy  : std_logic := '0';
    signal vdcq_data_i     : std_logic_vector(31 downto 0) := (others => '0');
    signal vdcq_we_i       : std_logic := '0';
    signal vdcq_pend_data  : std_logic_vector(31 downto 0) := (others => '0');
    signal vdcq_pend_valid : std_logic := '0';

    -- Address for a READ of the VDC data port. Reads used to return the last
    -- byte WRITTEN, which made the capture buffer effectively write-only --
    -- and the C128 editor draws its cursor by READ-MODIFY-WRITING the
    -- attribute byte. It read whatever was last written, set its cursor bit in
    -- that, and wrote the result back, so the cell under the cursor ended up
    -- with whatever attributes the stale byte happened to carry. On screen
    -- that was an underline following the cursor around.
    signal vdc_read_addr : unsigned(15 downto 0) := (others => '0');

    signal dbg_echo_count : unsigned(7 downto 0) := (others => '0');

    -- STICKY BOOT-PATH HITS, latched in hardware.
    --
    -- Firmware cannot answer this by polling. It reads the flags, the bank and
    -- the PC as separate register accesses about a microsecond apart, and at
    -- 7.4 MHz the CPU has moved on long before the third read -- so an
    -- "is this an opcode fetch" test is always stale, and the bank/PC pairing
    -- is meaningless. Three probe attempts failed on exactly that.
    --
    -- Latched HERE, where cpu_addr and cpu_opfetch are coherent in the same
    -- clock, one bit per boot milestone, sticky until reset:
    -- Codex's disassembly of the decision, which is what these track:
    --   $F8:01A2  LDA $D20C
    --   $F8:01A5  BNE $01BA     nonzero -> graphics SKIPPED
    --   $F8:01A7  BIT $D0B0
    --   $F8:01AA  BVS $01E0     40-column animation
    --   $F8:01AC  BIT $D505
    --   $F8:01AF  BMI $01E0     40-column animation
    --   $F8:01B6  JML $F9DA00   80-column image
    --
    -- $00 IS sufficient for $D20C -- there is no other acceptable value -- so
    -- $01BA is the bit that matters: it fires only if our read still returned
    -- nonzero. Seeing $01A2 without $1400 proves nothing by itself.
    --
    --   b0  $F8:01A2  the read happened
    --   b1  $F8:01E0  40-column animation selected
    --   b2  $00:1400  the copied 40-column program EXECUTES
    --   b3  $F9:DA00  80-column image selected
    --   b4  $F8:01BA  D20C READ NONZERO, graphics skipped
    -- b5 is a POSITIVE CONTROL: set by the FIRST opcode fetch of any kind.
    -- Without it, "no bits set" cannot be told apart from "the latch never
    -- works" -- which is exactly the ambiguity that made four earlier probe
    -- readings worthless.
    signal boot_hits : std_logic_vector(5 downto 0) := "000000";
    -- Bank seen at the $01A2 fetch. $AA means never reached.
    signal boot_bank : std_logic_vector(7 downto 0) := X"AA";

    function scpu_rom_address(cpu_address : std_logic_vector(23 downto 0);
                              alt_kernal  : std_logic;
                              c64_mode    : std_logic)
        return unsigned is
        variable addr : unsigned(25 downto 0);
    begin
        -- Bank $00's ROM windows are served from the SAME storage as 65816
        -- bank $01, the writable ROM shadow -- NOT from the immutable ROM
        -- image. The SCPU128 hardware findings confirm this: banks $00 and $01
        -- show identical 256-byte CRC fingerprints at $A000, $C000 and $E000
        -- in C128 mode, differing only in RAM regions.
        --
        -- This matters because the DOS patches the shadow at run time. At
        -- $ED69 it copies its table of JML dispatch vectors out of ROM bank
        -- $F9 into $01:FC80, and CMD's KERNAL patches assume the executing
        -- copy is the patched one (for example CMD overwrites the PHA at
        -- $E528 that the stock C128 PLA at $E531 pairs with). Serving bank
        -- $00 straight from the ROM image makes every such patch invisible
        -- and desynchronises the stack.
        --
        -- The shadow lives in private SDRAM, outside the public 16 MB SuperRAM
        -- window, and must be preloaded before the core runs.
        -- ALT KERNAL WINDOW.
        --
        -- The C128 half of the EPROM carries a SECOND $E000-$FFFF image, at
        -- bank $01 $2000-$3FFF (file offset 0x12000-0x13FFF). $D07E selects
        -- it, $D07D/$D07F selects MAIN back, and the swap is visible to the
        -- very next fetch: MAIN $E015 "STA $D07E" falls through into ALT $E018
        -- "SEC / XCE", and ALT $E015 "STA $D07F" falls back into MAIN $E018
        -- "JSR $E0CD".
        --
        -- Without this the entire SuperCPU personality init is skipped: native
        -- mode, the $D0B3 optimisation default, the $D210 stub, the SIMM sizer
        -- at $F8:086C reached by ALT $E080's JSL, and the routine at $F8:0950
        -- that patches the size digits straight into the banner string
        -- ("STA $01F6CB" / "STA $01F6CC" -- the only such stores in the image).
        --
        -- Offset is exactly -$C000. Proved by the DOS's own patcher at $ED69,
        -- which writes every KERNAL patch to BOTH $01:FC80 and $01:3C80 (and
        -- $01:FE8C / $01:3E8C). ALT and MAIN vectors are identical.
        --
        -- ONLY $E000-$FFFF moves. $C000-$DFFF must not: shadow $0000-$1FFF is
        -- SuperCPU code executed in place via JSL $01:0100/$014F/$0197/...
        -- The writable shadow is doubled: one private 64K bank for each
        -- personality. GO64 switches between one instruction and the next, so
        -- selecting the backing store must remain combinational.
        if c64_mode = '1' then
            addr := unsigned(g_c64_rom_base(25 downto 0));
        else
            addr := unsigned(g_c128_rom_base(25 downto 0));
        end if;
        if alt_kernal = '1' and cpu_address(15 downto 13) = "111" then
            -- THE ALT OFFSET DIFFERS BETWEEN THE TWO HALVES.
            --
            -- C128 half: $E000 -> $2000, offset -$C000, proved by the DOS's own
            -- patcher at $ED69 writing every KERNAL patch to BOTH $01:FC80 and
            -- $01:3C80.
            --
            -- C64 half: $E000 -> $6000, offset -$8000. CMD's installer at
            -- $F8:01F8 copies ROM $F8:8000-$9FFF to bank $01:$6000-$7FFF,
            -- then $D07E exposes that installed alternate KERNAL. Mapping it
            -- to $8000-$9FFF instead reaches an unpopulated shadow region: an
            -- interrupt while the gate is open maps logical $FF48 to zero at
            -- $9F48 and falls into a repeating BRK loop. The valid alternate
            -- IRQ dispatch at bank $01:$7F48 begins with JMP $8739.
            if c64_mode = '1' then
                addr(15 downto 13) := "011";
            else
                addr(15 downto 13) := "001";
            end if;
            addr(12 downto 0)  := unsigned(cpu_address(12 downto 0));
        else
            addr(15 downto 0) := unsigned(cpu_address(15 downto 0));
        end if;
        return addr;
    end function;

    -- The two C128 physical RAM banks are shadows of the HOST machine's RAM.
    -- They must live in storage disjoint from SuperRAM window bank $01, which
    -- is the writable ROM shadow that scpu_rom_address() serves bank $00's ROM
    -- windows from. Mapping C128 RAM bank 1 there (the old "addr(16) := CR
    -- bit 6") let the KERNAL's own RAM writes land on top of the ROM image the
    -- CPU executes from -- the C128 boot does exactly that, storing $FF05,X
    -- for X=$3F..$00 with CR bit 6 set, which is the KERNAL jump table.
    --
    -- The logical translator uses $00/$F7 as internal bank tags. The final
    -- address mapper below sends both to private backing stores; explicit CPU
    -- accesses to $F6/$F7 still reach the documented relocated SIMM banks.
    constant c_c128_ram_bank1_window : std_logic_vector(7 downto 0) := X"F7";

    function c128_ram_window_bank(bank_sel : std_logic)
        return std_logic_vector is
    begin
        if bank_sel = '1' then
            return c_c128_ram_bank1_window;
        end if;
        return X"00";
    end function;

    function c128_common_ram_hit(cpu_address : std_logic_vector(23 downto 0);
                                 regs : t_c128_mmu_regs)
        return boolean is
        variable low_hit : boolean;
        variable high_hit : boolean;
    begin
        if cpu_address(23 downto 16) /= X"00" then
            return false;
        end if;

        -- The four common-memory sizes are powers of two. Decode their
        -- address prefixes directly instead of putting two variable 16-bit
        -- comparators in the CPU-to-memory critical path.
        case regs(6)(1 downto 0) is
        when "00" =>
            low_hit := cpu_address(15 downto 10) = "000000";
            high_hit := cpu_address(15 downto 10) = "111111";
        when "01" =>
            low_hit := cpu_address(15 downto 12) = "0000";
            high_hit := cpu_address(15 downto 12) = "1111";
        when "10" =>
            low_hit := cpu_address(15 downto 13) = "000";
            high_hit := cpu_address(15 downto 13) = "111";
        when others =>
            low_hit := cpu_address(15 downto 14) = "00";
            high_hit := cpu_address(15 downto 14) = "11";
        end case;

        return (regs(6)(2) = '1' and low_hit) or
               (regs(6)(3) = '1' and high_hit);
    end function;

    function c128_logical_ram_address(cpu_address : std_logic_vector(23 downto 0);
                                      regs : t_c128_mmu_regs)
        return std_logic_vector is
        variable addr : std_logic_vector(23 downto 0);
    begin
        addr := cpu_address;

        if cpu_address(23 downto 16) /= X"00" then
            return addr;
        end if;

        -- $0000/$0001 are the 8502 CPU port on a real C128. Keep them in
        -- bank 0 instead of letting the page relocation registers move them.
        if cpu_address(15 downto 1) = "000000000000000" then
            addr(23 downto 16) := X"00";
            return addr;
        end if;

        if cpu_address(15 downto 8) = X"00" then
            -- Only bit 0 of P0H is a bank select on a stock 128K machine
            -- ($D50B reads $20 = two 64K banks). Real hardware reads P0H=$F0,
            -- so letting all four bits through would manufacture banks.
            addr(23 downto 16) := c128_ram_window_bank(regs(8)(0));
            addr(15 downto 8) := regs(7);
            addr(7 downto 0) := cpu_address(7 downto 0);
            return addr;
        end if;

        if cpu_address(15 downto 9) = "0000000" then
            addr(23 downto 16) := c128_ram_window_bank(regs(10)(0));
            addr(15 downto 8) := regs(9);
            addr(7 downto 0) := cpu_address(7 downto 0);
            return addr;
        end if;

        -- P0/P1 are exchanges, not one-way aliases. Accessing the selected
        -- page in its selected physical bank reaches the original page 0/1.
        -- The source-page cases above have priority when a pointer retains its
        -- identity value. Only bit 0 of P0H/P1H selects a bank on a 128K C128.
        if cpu_address(15 downto 8) = regs(7) and
           regs(8)(0) = regs(0)(6)
        then
            addr(23 downto 16) := X"00";
            addr(15 downto 8) := X"00";
            addr(7 downto 0) := cpu_address(7 downto 0);
            return addr;
        end if;

        if cpu_address(15 downto 8) = regs(9) and
           regs(10)(0) = regs(0)(6)
        then
            addr(23 downto 16) := X"00";
            addr(15 downto 8) := X"01";
            addr(7 downto 0) := cpu_address(7 downto 0);
            return addr;
        end if;

        if c128_common_ram_hit(cpu_address, regs) then
            addr(23 downto 16) := X"00";
            return addr;
        end if;

        -- Stock C128 has two 64K RAM banks; CR bit 6 selects bank 1.
        addr(23 downto 16) := c128_ram_window_bank(regs(0)(6));
        return addr;
    end function;

    function c128_common_ram_visible(cpu_address : std_logic_vector(23 downto 0);
                                    regs : t_c128_mmu_regs)
        return boolean is
    begin
        return c128_common_ram_hit(cpu_address, regs);
    end function;

    -- 65816 banks $F8-$FF are the SuperCPU's own ROM, reachable by the DOS
    -- through 24-bit long addressing. The 128 KB DOS image occupies
    -- $F8:0000-$F9:FFFF: bank $F8 is the C64 personality (lower 64 KB of the
    -- image) and bank $F9 is the C128 personality (upper 64 KB). Banks
    -- $FA-$FF mirror that pair, so only address bit 16 - the bank LSB -
    -- selects which half is visible.
    --
    -- The DOS depends on this. At $ED69 it runs
    --     LDA $F9FC80,X  /  STA $01FC80,X
    -- to copy its table of JML vectors out of ROM into the writable bank $01
    -- ROM shadow. Without this mapping those reads return uninitialised
    -- SuperRAM, the DOS installs a garbage jump table, and the next dispatch
    -- through it lands the program counter in an arbitrary bank.
    function is_scpu_rom_bank(cpu_address : std_logic_vector(23 downto 0))
        return boolean is
    begin
        return cpu_address(23 downto 19) = "11111";
    end function;

    function scpu_rom_bank_address(cpu_address : std_logic_vector(23 downto 0))
        return unsigned is
        variable addr : unsigned(25 downto 0);
    begin
        addr := unsigned(g_rom_base(25 downto 0));
        addr(16 downto 0) := unsigned(cpu_address(16 downto 0));
        return addr;
    end function;

    function scpu_ram_address(cpu_address : std_logic_vector(23 downto 0);
                              regs : t_c128_mmu_regs;
                              c64_mode : std_logic)
        return unsigned is
        variable addr : unsigned(25 downto 0);
        variable logical_addr : std_logic_vector(23 downto 0);
    begin
        logical_addr := c128_logical_ram_address(cpu_address, regs);

        -- Logical banks $00/$01 are on-board SRAM in a real SuperCPU and are
        -- not part of the fitted SIMM. Keep all hidden C128 state outside the
        -- public SuperRAM window so banks $02-$F7 retain their documented
        -- meanings and the 16 MB sizing walk cannot overwrite live state.
        if cpu_address(23 downto 16) = X"00" then
            if logical_addr(23 downto 16) = c_c128_ram_bank1_window then
                addr := unsigned(g_c128_ram1_base(25 downto 0));
            else
                addr := unsigned(g_c128_ram0_base(25 downto 0));
            end if;
            addr(15 downto 0) := unsigned(logical_addr(15 downto 0));
        elsif cpu_address(23 downto 16) = X"01" then
            if c64_mode = '1' then
                addr := unsigned(g_c64_rom_base(25 downto 0));
            else
                addr := unsigned(g_c128_rom_base(25 downto 0));
            end if;
            addr(15 downto 0) := unsigned(cpu_address(15 downto 0));
        elsif cpu_address(23 downto 16) = X"F6" then
            -- Physical SIMM bank $00, relocated around on-board SRAM.
            addr := unsigned(g_ram_base(25 downto 0)) +
                    resize(unsigned(cpu_address(15 downto 0)), addr'length);
        elsif cpu_address(23 downto 16) = X"F7" then
            -- Physical SIMM bank $01, relocated around on-board SRAM.
            addr := unsigned(g_ram_base(25 downto 0)) +
                    to_unsigned(16#10000#, addr'length) +
                    resize(unsigned(cpu_address(15 downto 0)), addr'length);
        else
            addr := unsigned(g_ram_base(25 downto 0)) +
                    resize(unsigned(cpu_address), addr'length);
        end if;
        return addr;
    end function;

    -- Bank-$00 view while CMD's boot map is active. The common reset stub and
    -- high ROM live in the lower 64K image. Native C128 boot then reaches its
    -- personality extension through $1000-$5FFF in the upper 64K image.
    function scpu_bootmap_address(cpu_address : std_logic_vector(23 downto 0);
                                  c64_mode : std_logic)
        return unsigned is
        variable addr : unsigned(25 downto 0);
    begin
        addr := unsigned(g_rom_base(25 downto 0));
        addr(15 downto 0) := unsigned(cpu_address(15 downto 0));
        addr(16) := '0';

        if c64_mode = '0' then
            case cpu_address(15 downto 12) is
            when X"1" | X"2" | X"3" | X"4" | X"5" =>
                addr(16) := '1';
            when others =>
                null;
            end case;
        end if;

        return addr;
    end function;

    function c128_system_rom_visible(cpu_address : std_logic_vector(23 downto 0);
                                     cr : std_logic_vector(7 downto 0);
                                     c64_mode : std_logic;
                                     pmap : std_logic_vector(2 downto 0))
        return boolean is
        alias loram : std_logic is pmap(0);
        alias hiram : std_logic is pmap(1);
    begin
        if cpu_address(23 downto 16) /= X"00" then
            return false;
        end if;

        -- C64 MODE. /GAME and /EXROM are treated as deasserted -- no Ultimax,
        -- no ROML/ROMH -- which deletes 24 of the PLA's 32 rows and leaves
        -- exactly two 3-bit slice compares:
        --     $A000-$BFFF  BASIC   iff LORAM and HIRAM
        --     $E000-$FFFF  KERNAL  iff HIRAM
        -- everything else being RAM. A SuperCPU cannot work under an Ultimax
        -- cartridge anyway, and the U2+ is the only thing in the port. The cost
        -- is that U2+ cartridge emulation is invisible inside C64 mode; that is
        -- additive to restore later.
        --
        -- $FF00-$FF04 needs no special case: in C64 mode the MMU is not decoded
        -- and plain KERNAL shows through, which is what hardware measures there
        -- (DD 8D 07 DD 4C).
        if c64_mode = '1' then
            if cpu_address(15 downto 13) = "101" then
                return loram = '1' and hiram = '1';
            end if;
            if cpu_address(15 downto 13) = "111" then
                return hiram = '1';
            end if;
            return false;
        end if;

        -- BASIC LO ROM: $4000-$7FFF when CR bit 1 selects ROM.
        if cpu_address(15 downto 14) = "01" then
            return cr(1) = '0';
        end if;

        -- BASIC HI ROM: $8000-$BFFF when CR bits 3-2 select BASIC.
        if cpu_address(15 downto 14) = "10" then
            return cr(3 downto 2) = "00";
        end if;

        -- System/KERNAL ROM: $C000-$CFFF and $E000-$FFFF when CR bits
        -- 5-4 select system ROM. Leave $D000-$DFFF to the I/O path.
        if cpu_address(15 downto 12) = X"C" then
            return cr(5 downto 4) = "00";
        end if;

        if cpu_address(15 downto 12) = X"E" or
           cpu_address(15 downto 12) = X"F"
        then
            if cpu_address(15 downto 8) = X"FF" then
                case cpu_address(7 downto 0) is
                when X"00" | X"01" | X"02" | X"03" | X"04" =>
                    return false;
                when others =>
                    null;
                end case;
            end if;

            return cr(5 downto 4) = "00";
        end if;

        return false;
    end function;

    function scpu_memory_address(cpu_address : std_logic_vector(23 downto 0);
                                 is_read : std_logic;
                                 bootmap : std_logic;
                                 alt_kernal : std_logic;
                                 cpu_rom_vector : std_logic;
                                 vector_pull : std_logic;
                                 regs : t_c128_mmu_regs;
                                 c64_mode : std_logic;
                                 pmap : std_logic_vector(2 downto 0))
        return unsigned is
        variable vector_addr : unsigned(25 downto 0);
    begin
        -- SuperCPU ROM banks $F8-$FF. Reads come from the ROM image; writes
        -- deliberately fall through to the SuperRAM window below so that a
        -- stray store cannot corrupt the ROM copy held in SDRAM. That matches
        -- real ROM behaviour: the write is discarded and the next read still
        -- returns the ROM contents.
        if is_read = '1' and is_scpu_rom_bank(cpu_address) then
            return scpu_rom_bank_address(cpu_address);
        end if;

        if bootmap = '1' and is_read = '1' and
           cpu_address(23 downto 16) = X"00"
        then
            case cpu_address(15 downto 12) is
            when X"1" | X"2" | X"3" | X"4" | X"5" =>
                if c64_mode = '0' then
                    return scpu_bootmap_address(cpu_address, c64_mode);
                end if;
            when X"8" | X"9" | X"A" | X"B" | X"C" | X"E" | X"F" =>
                return scpu_bootmap_address(cpu_address, c64_mode);
            when others =>
                null;
            end case;
        end if;

        -- INTERRUPT VECTOR ROUTING. With KERNAL visible, native-mode vectors
        -- ($FFE4-$FFEF) come from the immutable CPU EPROM. In C64 mode the
        -- SuperCPU also reroutes emulation-mode vector pulls to CPU ROM while
        -- hardware registers, system 1 MHz, DOS extensions or RAMLink mode is
        -- active. VICE models these exact conditions in
        -- scpu64_interrupt_reroute(), and CMD's hardware-vector table lists all
        -- four independently.
        --
        -- This distinction is essential during JiffyDOS. Its timed routines
        -- open $D07E; an IRQ in that interval must take the CPU-ROM vector at
        -- $F8:FFFE (which points to $FC94). Taking the writable main vector
        -- instead points at $FF48, which the alternate KERNAL maps to the
        -- deliberately empty $01:7F48 and enters a repeating BRK loop.
        -- If the KERNAL is banked out, none of these routes applies and bank-0
        -- RAM wins below.
        if bootmap = '0' and is_read = '1' and vector_pull = '0' and
           c128_system_rom_visible(cpu_address, regs(0), c64_mode, pmap) and
           cpu_address(15 downto 4) = X"FFE"
        then
            vector_addr := unsigned(g_rom_base(25 downto 0));
            vector_addr(15 downto 0) := unsigned(cpu_address(15 downto 0));
            return vector_addr;
        end if;

        if bootmap = '0' and is_read = '1' and vector_pull = '0' and
           c128_system_rom_visible(cpu_address, regs(0), c64_mode, pmap) and
           cpu_address(15 downto 4) = X"FFF"
        then
            if c64_mode = '1' and cpu_rom_vector = '1' then
                return scpu_rom_bank_address(cpu_address);
            else
                return scpu_rom_address(cpu_address, '0', c64_mode);
            end if;
        end if;

        if c128_common_ram_visible(cpu_address, regs) then
            return scpu_ram_address(cpu_address, regs, c64_mode);
        end if;

        if is_read = '1' and c128_system_rom_visible(cpu_address, regs(0), c64_mode, pmap) then
            return scpu_rom_address(cpu_address, alt_kernal, c64_mode);
        end if;

        return scpu_ram_address(cpu_address, regs, c64_mode);
    end function;

    function scpu_io_internal(cpu_address : std_logic_vector(23 downto 0))
        return boolean is
    begin
        case cpu_address(15 downto 4) is
        when X"D07" => return true;   -- SuperCPU control registers
        when X"D0B" => return true;   -- SuperCPU hardware registers
        when others => null;
        end case;

        case cpu_address(15 downto 8) is
        when X"D2" | X"D3" => return true;   -- SuperCPU private RAM
        when X"D5"         => return true;   -- 8722 MMU model
        when X"D6"         => return false;  -- real VDC, not the model
        when others        => return false;
        end case;
    end function;

    function is_io_address(cpu_address : std_logic_vector(23 downto 0);
                           cr : std_logic_vector(7 downto 0);
                           c64_mode : std_logic;
                           pmap : std_logic_vector(2 downto 0))
        return boolean is
    begin
        -- Bank $01 is the physical home of the SuperCPU's on-board SRAM.
        -- Its $D200-$D3FF bytes are the same storage exposed through the
        -- gated bank-$00 I/O mirror. Long accesses such as STA $01D201 are
        -- therefore private-SRAM accesses even though ordinary I/O decode is
        -- otherwise restricted to bank $00.
        if cpu_address(23 downto 16) = X"01" and
           (cpu_address(15 downto 8) = X"D2" or
            cpu_address(15 downto 8) = X"D3")
        then
            return true;
        end if;

        if cpu_address(23 downto 16) /= X"00" or
           cpu_address(15 downto 12) /= X"D"
        then
            return false;
        end if;

        if c64_mode = '1' then
            -- The complete $D000-$DFFF window follows the C64 PLA. SuperCPU
            -- register addresses are private only while I/O is visible; with
            -- I/O banked out they are ordinary character-ROM reads or RAM
            -- writes. Claiming them by address alone makes bitmap data written
            -- under I/O accidentally operate $D072/$D0B2 and the other control
            -- registers.
            return pmap(2) = '1' and (pmap(1) or pmap(0)) = '1';
        end if;

        return cr(0) = '0';
    end function;

    -- The 8563 VDC needs a recovery cycle: "after a real VDC access, another
    -- VDC access is blocked during the following 1 MHz cycle so the VDC can
    -- complete the operation" (SCPU128 hardware findings). Hammering
    -- $D600/$D601 back to back returns junk, which leaves the KERNAL's screen
    -- init polling registers 18/19 forever.
    -- Which bank-$00 writes are mirrored into the host C128's RAM.
    --
    -- Bank $00 is the active RAM image and lives in FPGA DRAM, so the real
    -- VIC-II cannot see it. Anything the VIC fetches directly -- screen,
    -- colour, sprites, bitmaps, character sets -- has to be written through to
    -- the C128 as well or it simply never appears.
    --
    -- The selection is the v2 $D0B3 optimisation encoding from Commodore World
    -- issue 22. A narrower window means fewer 1 MHz host cycles and a faster
    -- machine, which is exactly the trade the real hardware exposes:
    --
    --   bits 7-6  bit 2   mirrored range
    --   00        1       $0000-$3FFF   VIC bank 0
    --   01        0       $4000-$7FFF   VIC bank 1
    --   00        0       $8000-$BFFF   VIC bank 2 / GEOS
    --   01        1       $C000-$FFFF   VIC bank 3
    --   10        0       $0400-$07FF   BASIC text screen
    --   10        1       (nothing)     full optimisation
    --   11        x       everything    no optimisation
    --
    -- Bit 0 is Z: '1' stops zero-page/stack mirroring for faster direct-page
    -- and stack access. Per the documentation it applies to the TRUE physical
    -- $0000-$01FF and is not moved by the MMU's page-relocation registers.
    -- Reset default is $C1 -- mirror everything except zero page and stack.
    --
    -- Every boundary here is a power of two, so these are slice equality tests
    -- rather than magnitude comparators -- which matters at 96% utilisation.
    --   $0000-$01FF  bits 15..9  = 0
    --   16K VIC bank bits 15..14 select it
    --   $0400-$07FF  bits 15..10 = 000001
    function mirror_window(cpu_address : std_logic_vector(23 downto 0);
                           optim       : std_logic_vector(7 downto 0);
                           c64         : std_logic)
        return boolean is
        alias a : std_logic_vector(15 downto 0) is cpu_address(15 downto 0);
    begin
        -- Only the active RAM image is ever mirrored. Bank $01 is the writable
        -- ROM shadow and $02+ is SuperRAM; neither has a host counterpart.
        if cpu_address(23 downto 16) /= X"00" then
            return false;
        end if;

        -- NEVER mirror the HOST HAND-OFF WORKSPACE.
        --
        -- $0B00-$0BFF is the cassette buffer, where the 6502 routine that
        -- writes the VDC for us lives, along with its parameters and its
        -- completion marker. $1300-$1BFF holds that routine's register table
        -- and the staged screen data.
        --
        -- All of it is host RAM, and without this guard every bank-$00 write
        -- the shadow makes is mirrored straight into it -- so the shadow can
        -- overwrite the routine, its parameters or its results WHILE THE HOST
        -- IS EXECUTING THEM. The shadow runs CMD's own DOS, which has every
        -- reason to use the cassette buffer, and the symptom matched: the
        -- completion flag at $0BF0 read as clobbered on every hand-off while
        -- the progress marker two bytes away at $0BF2 survived intact.
        --
        -- That false failure signal then drove the adaptive delay to its
        -- ceiling and kept re-arming block copies that were interrupted
        -- mid-flight, which is what scrambled the character set.
        --
        -- Excluding these is safe for the shadow: its own RAM still holds
        -- whatever it wrote, because the mirror exists only so the VIC can see
        -- the screen. All this costs is that the VIC cannot see the shadow's
        -- copy of a region the host is using as scratch, which is exactly the
        -- point.
        -- ONLY WHILE THE HAND-OFF WORKSPACE IS ACTUALLY IN USE, i.e. NOT in
        -- C64 mode.
        --
        -- These holes exist so the shadow cannot scribble on the 6502 routine
        -- and staged data the hand-off plants in host RAM. But the VIC-II reads
        -- HOST RAM, so a hole here means anything a program writes into that
        -- range never reaches the host and the VIC keeps displaying whatever
        -- was there before. On a C64 both ranges are ordinary free RAM that
        -- games use: measured, Stunt Car Racer's title screen came up with a
        -- corrupted band.
        --
        -- In C64 mode there is no hand-off at all -- firmware skips it, since
        -- nothing reads the VDC there -- so the workspace is unused and the
        -- exclusions cost 2.5 KB of the game's memory for nothing.
        --
        -- host_vdc_blit_pages() is reachable only through host_vdc_blit(),
        -- which is gated on the mode, so nothing plants anything here while
        -- c64 is set. If that ever stops being true, a game will corrupt the
        -- hand-off routine instead and the display will break in ways that look
        -- nothing like this.
        if c64 = '0' then
            if unsigned(a) >= X"0B00" and unsigned(a) <= X"0BFF" then
                return false;
            end if;

            if unsigned(a) >= X"1300" and unsigned(a) <= X"1BFF" then
                return false;
            end if;
        end if;

        -- In C128 mode, never mirror the I/O window. The physical MMU remains
        -- configured with I/O visible, so a host write would hit the chipset.
        --
        -- is_io_address() only diverts $D000-$DFFF to the real chipset when the
        -- MMU has I/O mapped IN (cr(0)='0'). When the C128 banks I/O OUT to
        -- reach the RAM underneath, that test goes false and the write falls
        -- through to the DRAM path -- and arrives here. But the host is parked
        -- at CR=$00 with I/O mapped in, so mirroring it lands on the real VIC,
        -- SID and CIAs instead of on RAM.
        --
        -- The KERNAL banks I/O out during its power-on RAM test, so this is hit
        -- within milliseconds of reset. Scribbling on CIA1 kills interrupts and
        -- the keyboard, which parks the editor with a frozen display -- exactly
        -- the failure this guard was added for.
        --
        -- In C64 mode the physical 8502 is parked with its internal port at
        -- $34, exposing RAM under I/O. Those writes must therefore mirror so
        -- VIC bank 3 can see bitmap and character data. Direct shadow I/O
        -- cycles are distinguished later by dma_req.io_cycle and temporarily
        -- assert /GAME to select the real chipset.
        -- C128: never mirror the I/O window (see the note above this block).
        -- C64: REVERTED to mirroring it. A blanket refusal here (tried, both
        -- modes, to match the reference's shouldMirror) caused GO64 screen
        -- rot: when the host port shows RAM under I/O, a colour write to
        -- $D800-$DBFF falls to the mirror path, and suppressing it left the
        -- colours stale. The reference only refuses $Dxxx when RAM-under-I/O
        -- is NOT accessible; replicating that condition faithfully is a bigger
        -- change than this branch's C64 hazard warrants, so the known-good C64
        -- behaviour stands and the hazard note above is retained for whoever
        -- revisits it.
        if c64 = '0' and a(15 downto 12) = X"D" then
            return false;
        end if;

        if c64 = '1' and a(15 downto 1) = "000000000000000" then
            return false;
        end if;


        -- $FF00-$FF07 is host-MMU space only in C128 mode. Keep it off the
        -- physical bus there: a leaked write could repoint the host's banking
        -- and send every later mirror to the wrong bank. In C64 mode this is
        -- ordinary RAM, and custom charsets legitimately occupy it (Mario's
        -- G glyph is exactly $FF00-$FF07), so it must follow the selected
        -- mirror window like the rest of VIC bank 3.
        if c64 = '0' and a(15 downto 3) = "1111111100000" then
            return false;
        end if;


        -- OPTIMISATION MODES, from the reference implementation.
        --
        -- .tmp/scpu-emu/Source/SuperCPU/registers.cpp applyOptimisation():
        -- the hardware reduces bits 7, 6, 2 and 0 to a FOUR-BIT selector, and
        -- its own comment is the warning we needed --
        --
        --   "The low B/Z flags are not merely status bits: ignoring them can
        --    select the opposite VIC bank or turn 'no mirroring' into heavy
        --    mirroring."
        --
        -- We had a two-bit decode on bits 7-6 with bit 2 used as an ad-hoc
        -- quadrant flip, giving four modes instead of nine. The default $C1
        -- happens to land on selector 13 (DEFAULT), which is why ordinary
        -- operation was fine -- but every mode a SuperCPU-NATIVE game selects
        -- landed on the wrong region, losing its graphics writes. Measured:
        -- Metal Dust and Stunt Car Racer, both written for the SuperCPU and
        -- both correct on real hardware, showed corrupted bands, sprite edge
        -- artefacts and stray characters here.
        --
        --   sel  region                     sel  region
        --   0,1  $8000-$BFFF (VIC bank 2)   8,9  $0400-$07FF (BASIC)
        --   2    $0000-$3FFF (VIC bank 0)   10,11 nothing (FULL)
        --   3    $0200-$3FFF                12,14 everything (NONE)
        --   4,5  $4000-$7FFF (VIC bank 1)   13,15 $0200-$FFFF (DEFAULT)
        --   6,7  $C000-$FFFF (VIC bank 3)
        --
        -- Selectors 3, 13 and 15 also exclude zero page and the stack; the
        -- others do not, which is why that test cannot live outside this case.
        case to_integer(unsigned'(optim(7) & optim(6) & optim(2) & optim(0))) is
        when 0 | 1  =>
            return a(15 downto 14) = "10";
        when 2      =>
            return a(15 downto 14) = "00";
        when 3      =>
            return a(15 downto 14) = "00" and a(15 downto 9) /= "0000000";
        when 4 | 5  =>
            return a(15 downto 14) = "01";
        when 6 | 7  =>
            return a(15 downto 14) = "11";
        when 8 | 9  =>
            return a(15 downto 10) = "000001";
        when 10 | 11 =>
            return false;
        when 12 | 14 =>
            return true;
        when others =>
            return a(15 downto 9) /= "0000000";
        end case;
    end function;

    function is_vdc_address(cpu_address : std_logic_vector(23 downto 0))
        return boolean is
    begin
        return cpu_address(15 downto 8) = X"D6";
    end function;

    function is_mmu_config_address(cpu_address : std_logic_vector(23 downto 0))
        return boolean is
        variable low : unsigned(15 downto 0);
    begin
        low := unsigned(cpu_address(15 downto 0));
        return cpu_address(23 downto 16) = X"00" and
               low >= X"FF00" and
               low <= X"FF04";
    end function;

    -- 8502 CPU-port read model.
    --
    -- Bit 7 has no pin and reads back the LATCH regardless of the DDR. Bits 6-0
    -- return the latch where the DDR drives and the pin where it does not.
    -- Reproduces both hardware snapshots exactly: latch $E7 / dir $2F gives $E7
    -- in C64 mode, latch $03 / dir $2F gives $43 in C128 mode after the
    -- KERNAL's "LDA $01 / AND #$1F / STA $01" at $EA6A.
    --
    -- Pin bit 4 reads 0 on this machine (cassette sense); a bare C64 reads 1.
    -- That affects tape routines only. No 6510 bit-6/7 decay is modelled: the
    -- 8502 does not show it and it would cost a counter.
    function cpu_port_read(ddr     : std_logic_vector(7 downto 0);
                           data    : std_logic_vector(7 downto 0);
                           sel_ddr : std_logic)
        return std_logic_vector is
        constant c_pins : std_logic_vector(7 downto 0) := "01101111";
        variable eff_dir : std_logic_vector(7 downto 0);
    begin
        if sel_ddr = '1' then
            return ddr;
        end if;
        eff_dir := '1' & ddr(6 downto 0);
        return (data and eff_dir) or (c_pins and not eff_dir);
    end function;

    function is_cpu_port_address(cpu_address : std_logic_vector(23 downto 0))
        return boolean is
        variable low : unsigned(15 downto 0);
    begin
        low := unsigned(cpu_address(15 downto 0));
        return cpu_address(23 downto 16) = X"00" and low <= X"0001";
    end function;

    function is_c128_mmu_address(cpu_address : std_logic_vector(23 downto 0))
        return boolean is
        variable low : unsigned(15 downto 0);
    begin
        low := unsigned(cpu_address(15 downto 0));
        return cpu_address(23 downto 16) = X"00" and
               low >= X"D500" and
               low <= X"D50B";
    end function;

    function c128_mmu_read_data(regs : t_c128_mmu_regs;
                                reg_index : natural)
        return std_logic_vector is
    begin
        if reg_index = 5 then
            -- Bits 4/5 report inactive GAME/EXROM to C128 reset code.
            return regs(5) or X"30";
        elsif reg_index = 8 or reg_index = 10 then
            return regs(reg_index) or X"F0";
        elsif reg_index = 11 then
            return X"20";
        elsif reg_index <= 11 then
            return regs(reg_index);
        end if;

        return X"FF";
    end function;

    function io_read_data(cpu_address : std_logic_vector(23 downto 0);
                          raster : unsigned(8 downto 0);
                          vic_flags : std_logic_vector(3 downto 0);
                          vic_mask : std_logic_vector(3 downto 0);
                          cia1_flags : std_logic_vector(4 downto 0);
                          cia1_mask : std_logic_vector(4 downto 0);
                          cia1_control_a : std_logic_vector(7 downto 0);
                          hwregs : std_logic;
                          sys_slow : std_logic;
                          soft_slow : std_logic;
                          dos : std_logic;
                          ramlink_on : std_logic;
                          optim : std_logic_vector(7 downto 0);
                          c64 : std_logic)
        return std_logic_vector is
        variable value : std_logic_vector(7 downto 0);
    begin
        value := X"00";

        case cpu_address(15 downto 0) is
        when X"D0B0" =>
            -- Bits 7-6 are the MACHINE MODE: 00 = SCPU128 native, 01 = C64.
            -- Measured as $01 and $41 on real SCPU128 hardware, and CMD's own
            -- cold start branches on bit 6 at $0128, $01A7 and $01BA -- it is
            -- what steers the boot down the C64 path. Low bits mirror $D0B3.
            value := optim and X"07";
            value(6) := c64;
        when X"D0B2" =>
            value := optim and X"07";
            value(7) := hwregs;
            value(6) := sys_slow;
        when X"D0B3" =>
            value := (optim and X"C0") or (optim and X"07");
        when X"D0B4" =>
            value := (optim and X"C0") or (optim and X"07");
        when X"D0B5" | X"D0B6" =>
            -- b7 JiffyDOS switch, b6 speed switch (1 = Normal). The switch
            -- state is patched in AFTER this function returns, exactly as
            -- $D505's col80 bit is -- passing them in as parameters fed two
            -- more signals into this large combinational mux and blew timing
            -- across the design (TNS -28.762).
            value := optim and X"07";
        when X"D0B8" | X"D0B9" =>
            value := optim and X"07";
            value(7) := soft_slow;
            value(6) := soft_slow or sys_slow;
        when X"D0BC" | X"D0BD" | X"D0BE" | X"D0BF" =>
            value := optim and X"07";
            value(7) := dos;
            value(6) := ramlink_on;
        when X"D011" =>
            value := X"1B";
            value(7) := raster(8);
        when X"D012" =>
            value := std_logic_vector(raster(7 downto 0));
        when X"D019" =>
            value := X"0" & vic_flags;
            if (vic_flags and vic_mask) /= "0000" then
                value(7) := '1';
            end if;
        when X"D01A" =>
            value := X"0" & vic_mask;
        when X"DC00" | X"DC01" | X"DD00" | X"DD01" =>
            -- CIA ports are active low. Until the FPGA core samples the real
            -- keyboard matrix, report idle inputs so RUN/STOP is not stuck.
            value := X"FF";
        when X"DC0D" =>
            value := "000" & cia1_flags;
            if (cia1_flags and cia1_mask) /= "00000" then
                value(7) := '1';
            end if;
        when X"DC0E" =>
            value := cia1_control_a;
        when X"DD0D" =>
            value := X"00";
        when others =>
            value := X"00";
        end case;

        return value;
    end function;

    function select_byte(word : std_logic_vector(31 downto 0);
                         sel : unsigned(1 downto 0))
        return std_logic_vector is
    begin
        case sel is
        when "00" =>
            return word(7 downto 0);
        when "01" =>
            return word(15 downto 8);
        when "10" =>
            return word(23 downto 16);
        when others =>
            return word(31 downto 24);
        end case;
    end function;

    function byte_enable(sel : unsigned(1 downto 0))
        return std_logic_vector is
    begin
        case sel is
        when "00" =>
            return "0001";
        when "01" =>
            return "0010";
        when "10" =>
            return "0100";
        when others =>
            return "1000";
        end case;
    end function;

    function write_data(data : std_logic_vector(7 downto 0);
                        sel : unsigned(1 downto 0))
        return std_logic_vector is
    begin
        case sel is
        when "00" =>
            return X"000000" & data;
        when "01" =>
            return X"0000" & data & X"00";
        when "10" =>
            return X"00" & data & X"0000";
        when others =>
            return data & X"000000";
        end case;
    end function;
    -- Replace one byte of a cache line (write-update).
    function merge_byte(word : std_logic_vector(31 downto 0);
                        data : std_logic_vector(7 downto 0);
                        sel  : unsigned(1 downto 0))
        return std_logic_vector is
        variable r : std_logic_vector(31 downto 0);
    begin
        r := word;
        case sel is
        when "00" =>
            r(7 downto 0) := data;
        when "01" =>
            r(15 downto 8) := data;
        when "10" =>
            r(23 downto 16) := data;
        when others =>
            r(31 downto 24) := data;
        end case;
        return r;
    end function;

    function perf_counter_byte(counters : t_perf_counters;
                               sel      : unsigned(5 downto 0))
        return std_logic_vector is
        variable counter_index : natural range 0 to 15;
    begin
        counter_index := to_integer(sel(5 downto 2));
        if counter_index > 10 then
            return X"FF";
        end if;
        case sel(1 downto 0) is
        when "00" =>
            return std_logic_vector(counters(counter_index)(7 downto 0));
        when "01" =>
            return std_logic_vector(counters(counter_index)(15 downto 8));
        when "10" =>
            return std_logic_vector(counters(counter_index)(23 downto 16));
        when others =>
            return std_logic_vector(counters(counter_index)(31 downto 24));
        end case;
    end function;

begin
    cpu_rom_vectors <= hwregs_enabled or sys_1mhz or dos_ext or ramlink;


    -- Queue head, as the DMA owner sees it.
    mirror_post_valid <= '0' when mq_count = 0 else '1';
    mirror_pending_valid <= mirror_post_valid or mirror_combine_valid;
    mirror_post_addr  <= mq_addr(to_integer(mq_head));
    mirror_post_data  <= mq_data(to_integer(mq_head));
    mirror_post_io    <= mq_io(to_integer(mq_head));
    mirror_post_uio   <= mq_uio(to_integer(mq_head));
    -- CPU-initiated expansion-bus cycles only; mirror writes are already
    -- attributed to c_perf_mirror and would swamp this.
    in_io_dma <= '1' when (mem_state = state_dma_req or mem_state = state_dma_wait)
                          and mirror_dma_active = '0' else '0';
    perf_debug_data <= perf_counter_byte(perf_snap, perf_debug_select);
    vdc_debug_data <= vdc_registers(to_integer(vdc_debug_select))
        when vdc_debug_select <= to_unsigned(36, vdc_debug_select'length)
        else X"FF";

    cpu_reset_n <= not (reset or soft_reset or not enable);
    -- HONOUR THE SPEED REGISTERS. This is what makes disk loading work.
    --
    -- sys_1mhz ($D0B2) and soft_1mhz ($D07A / $D07B, i.e. POKE 53370,0 and
    -- POKE 53371,0) were set and faithfully reported back, but NOTHING EVER
    -- READ THEM: cpu_ce followed the original free-running half-rate divider,
    -- so every request to slow down was silently ignored and the 65816 kept
    -- running flat out at roughly 4x.
    --
    -- That is not cosmetic. CMD's documentation is explicit that fast loaders
    -- and JiffyDOS encode data in the TIMING BETWEEN EDGES and that the remedy
    -- is to drop to 1 MHz for the load -- which CMD's own patched KERNAL does
    -- by writing $D07A before an IEC transfer. Ignoring it ran the serial bus
    -- bit-banging four times too fast, and loading from disk failed.
    --
    -- phi2_tick is one clock pulse per PHI2 period, generated from the real
    -- PHI2 pin edge in slot_timing.vhd, so gating on it gives the host's own
    -- 1 MHz. Its only qualifier there (allow_tick_h) is a glitch filter and is
    -- unrelated to /DMA, so ticks continue while we hold the bus -- which is
    -- exactly when the shadow runs.
    --
    -- Both registers reset to '0', so at boot this is bit-identical to the
    -- previous speed selection and the slow path is unreachable until software
    -- asks for it.
    -- ~1 MHz FROM A FREE-RUNNING DIVIDER, NOT FROM phi2_tick.
    --
    -- Gating cpu_ce on phi2_tick did not slow the CPU, it STOPPED it: a bare
    -- POKE 53370,0 -- which does nothing but set soft_1mhz -- froze the
    -- machine outright. phi2_tick looks healthy on inspection (generated from
    -- the real PHI2 pin edge in slot_timing.vhd, its allow_tick_h qualifier
    -- released by a free-running counter, and correctly mapped through the
    -- bridge), so why it delivers no usable cycles here is NOT understood.
    --
    -- Rather than keep guessing at it, derive the enable from the system clock
    -- instead. 62.5 MHz / 62 = 1.008 MHz, close enough for the IEC bit-banging
    -- this exists to serve, and it cannot be gated by PHI2, by /DMA, or by any
    -- bus state.
    --
    -- Only soft_1mhz ($D07A / $D07B) is honoured, not sys_1mhz ($D0B2 bit 6):
    -- the ROM sets the system speed during its own init, and honouring that
    -- parked the whole boot at 1 MHz. soft_1mhz is the transient request
    -- CMD's patched KERNAL asserts around an IEC transfer and clears again.
    p_slow_div: process(clock)
    begin
        if rising_edge(clock) then
            slow_ce <= '0';
            if slow_div = g_clock_hz / 1_000_000 - 1 then
                slow_div <= (others => '0');
                slow_ce  <= '1';
            else
                slow_div <= slow_div + 1;
            end if;

            -- 62.5 MHz * 8/25 = exactly 20 MHz. Keep this accumulator
            -- free-running through slow mode so returning to Turbo does not
            -- phase-lock the accelerator clock to a software speed switch.
            if reset = '1' or soft_reset = '1' or enable = '0' then
                turbo_phase <= (others => '0');
            elsif turbo_phase >= c_turbo_wrap then
                turbo_phase <= turbo_phase - c_turbo_wrap;
            else
                turbo_phase <= turbo_phase + c_turbo_step;
            end if;
            -- DROP TO 1 MHz AUTOMATICALLY FOR IEC, as well as on request.
            --
            -- The serial bus is bit-banged with cycle-counted delays, so it
            -- only works at stock speed -- measured: at ~7.4x the drive is
            -- never even addressed, and at 1 MHz transfers work. CMD's KERNAL
            -- is supposed to ask for this by writing $D07A, and demonstrably
            -- does not here, which is why POKE 53370,0 was needed by hand
            -- before every load.
            --
            -- iec_hold is already reloaded to 50000 on every CIA2 access (see
            -- the watchdog above) and counted down at 1 MHz. Slowing while it
            -- is within 1000 counts of full means: slow throughout a transfer,
            -- since accesses land every few microseconds and keep reloading
            -- it, and back to full speed about a millisecond after the last
            -- one.
            --
            -- The 1 ms tail is deliberately much shorter than the 50 ms the
            -- hand-off defer uses. A game that writes $DD00 once to set the
            -- VIC bank should lose a millisecond, not fifty.
            -- WHO DECIDES WE ARE AT 1 MHz.
            --
            -- Measured against a real SuperCPU 128, same drive and program,
            -- with a delay added between byte reads:
            --     real card 736 bytes, ours 217. Without the delay, both 736.
            --
            -- Our watchdog holds 1 MHz for 50 ms after any CIA2 access, so the
            -- gap between reads runs at 1 MHz too -- a FOR I=1 TO 20 costing
            -- the real card ~50 us at 20 MHz costs us ~1 ms. DIRECTORY does
            -- far more per line than that, which is why it dies after the
            -- header while a tight GET# loop is perfect. Shortening the hold
            -- is no better: at 1 ms it expired INSIDE the gap and the shadow
            -- jumped to 7.4x for the next sample.
            --
            -- The real card drops to 1 MHz only for the transfer and runs the
            -- rest at full speed, because the ROM says when: $D072 sets
            -- sys_1mhz and $D073 clears it. We decode both and then never used
            -- them -- the watchdog exists only because we ignored the signal
            -- already being sent.
            --
            -- trust_rom picks the authority at RUN TIME, because the note
            -- above records that honouring sys_1mhz once parked the whole boot
            -- at 1 MHz, and one bitstream should settle that rather than
            -- gamble on it.
            if trust_rom = '1' then
                slow_mode <= soft_1mhz or sys_1mhz or jiffy_slow or not turbo;
            else
                slow_mode <= soft_1mhz or iec_slow or jiffy_slow or not turbo;
            end if;

            -- LOCKSTEP WITH THE HOST, not merely the same average rate.
            --
            -- slow_ce came from a free-running /62 divider: 1.008 MHz against
            -- the host's 1.0227 (NTSC) or 0.9852 (PAL). Close, but unlocked --
            -- and every IEC access is a DMA cycle that waits for a BA/AEC
            -- window on the host bus, so the stall it incurs depends on the
            -- phase between the two clocks. That phase walks a full turn every
            -- 44-68 us, which is SHORTER THAN ONE JIFFYDOS BYTE.
            --
            -- Measured symptom: `@` printed "62,F'" -- the start of
            -- "62, FILE NOT FOUND,00,00" correct, the rest corrupt -- and a
            -- directory listing produced drive activity and no output. Where it
            -- breaks depends on the starting phase, so it varies run to run.
            --
            -- phi2_tick is one pulse per PHI2 period, so this gives exactly one
            -- CPU cycle per host cycle. I/O completes inside its own cycle as
            -- the 8502's does, and any extra stall is aligned to PHI2 instead
            -- of sliding against it. It also makes 1 MHz genuinely 1 MHz.
            -- FALLING edge, not rising: an I/O read must cost ONE host
            -- cycle, and on phi2_tick it cost two.
            --
            -- At 62.5 MHz prepare_dma fires at phase_l = 23 (368 ns after the
            -- falling edge) but phi2_tick fires at phase_l = 30 (480 ns, the
            -- rising edge). Clocking on phi2_tick put the request up AFTER
            -- prepare_dma had passed, so the master waited a whole period and
            -- acked at the next falling edge: LDA $DD00 took 5 host cycles
            -- where an 8502 takes 4. Writes escaped it, retiring on rack.
            --
            -- MEASURED CONSEQUENCE: a directory read returned 704 bytes with
            -- the VIC blanked and 588 with it on -- 16.5% silently lost to
            -- badlines, against a predicted ~18% collision rate. A real 8502
            -- is badline-stalled too and real JiffyDOS does not lose a sixth
            -- of a directory, so the ROM already dodges badlines by starting
            -- each byte where it fits. Our 25% read overrun corrupts both that
            -- estimate and its $D012 raster read, so the dodge misses.
            --
            -- On phi2_fall the request is up within a clock or two, well
            -- before prepare_dma, and dispatches in the SAME period. It is
            -- also more faithful: a 6502 presents its address at the start of
            -- PHI1, which is the falling edge, so we were half a cycle late.
            phi2_fall_pipe <= phi2_fall_pipe(phi2_fall_pipe'high - 1 downto 0)
                              & phi2_fall;
            if slow_mode = '1' then
                -- phi2_fall_pipe'high is phi2_fall delayed
                -- c_slow_ce_delay-1 clocks; ce_src registers it once more.
                ce_src <= phi2_fall_pipe(phi2_fall_pipe'high);
            elsif reset = '1' or soft_reset = '1' or enable = '0' then
                ce_src <= '0';
            elsif c64_mode = '0' then
                -- C128 performance and MMU-write pacing were calibrated
                -- against this completion-driven source: consume a ready
                -- window immediately while retaining the two-clock minimum
                -- between CPU advances. Applying the C64 fixed cadence here
                -- reduced the measured effective rate to about 14.2 MHz and
                -- regressed the 40-column TI benchmark from 48 to 58.
                ce_src <= not (cpu_ce and cpu_rdy_in);
            else
                -- C64 mode needs a phase-stable, exact 20 MHz cadence. The
                -- completion-driven source ran cache-heavy code about 30%
                -- faster than xscpu64 and changed its phase whenever readiness
                -- changed, breaking cycle-counted raster searches even when
                -- each individual VIC access had correct host-bus timing.
                if turbo_phase >= c_turbo_wrap then
                    ce_src <= '1';
                else
                    ce_src <= '0';
                end if;
            end if;
        end if;
    end process;

    -- ce_src is registered in p_slow_div. Selecting the slow/Turbo source
    -- inline here is what previously failed timing at -0.287 ns.
    -- cpu_rdy_in IS REQUIRED, and its absence is why JiffyDOS garbles.
    --
    -- In slow mode ce_src is bare phi2_fall, so without this term the
    -- shadow advances on every host cycle whether or not the access has
    -- completed. Reads served from shadow memory finish inside the cycle,
    -- which is why 1 MHz benchmarks looked correct - but a $DD00 read is a
    -- real bus cycle that waits for a window, and the CPU walked past it
    -- and took stale data. That is every IEC sample: corrupt DIRECTORY,
    -- phantom FILE NOT FOUND, gibberish from a bare @.
    --
    -- Measured first, so this is not a guess: debug select $A showed
    -- iec_slow and slow_mode asserting 20000 of 20000 samples through an
    -- @, so the slowdown engages and the fault is inside 1 MHz mode.
    -- The old repo, where JiffyDOS works, gates cpu_ce on cpu_rdy_in.
    -- At 1 MHz, BA/RDY also holds local opcode and shadow-RAM reads. Metal
    -- Dust relies on those VIC steals to move the phase of its $D012 search;
    -- without them every retry has the same phase and can miss forever.
    cpu_ce      <= enable and host_owned and cpu_rdy_in and ce_src and
                   not (slow_mode and not ba and cpu_we);
    running_i   <= enable and host_owned and not reset and not soft_reset;
    mem_access  <= running_i and (cpu_vda or cpu_vpa);
    mem_read    <= mem_access and cpu_we;
    mem_write   <= mem_access and not cpu_we;
    -- The C128's own IRQ, straight off the expansion port. CIA1 is the real
    -- chip reached over DMA, so its timer interrupts are genuine: this is
    -- what drives the jiffy clock, the cursor blink and the keyboard scan.
    -- Firmware can mask it again via the control register if a bring-up
    -- problem needs interrupts out of the way.
    cpu_irq_n   <= irq_n;

    -- Diagnostic-only SignalTap bus. This is intentionally not consumed by
    -- logic; keep/preserve/noprune above make it a stable compact probe point.
    stp_trace(0) <= irq_n;
    stp_trace(1) <= nmi_n;
    stp_trace(2) <= cpu_irq_n;
    stp_trace(3) <= acc_vpb;
    stp_trace(4) <= acc_vpa;
    stp_trace(5) <= acc_vda;
    stp_trace(6) <= acc_we;
    stp_trace(7) <= c64_mode;
    stp_trace(31 downto 8) <= acc_addr;
    stp_trace(39 downto 32) <= acc_d_out;
    stp_trace(47 downto 40) <= cpu_d_in;
    stp_trace(63 downto 48) <= cpu_debug_pc;
    stp_trace(71 downto 64) <= cpu_debug_ir;
    stp_trace(87 downto 72) <= std_logic_vector(dma_req_i.address);
    stp_trace(95 downto 88) <= dma_req_i.data;
    stp_trace(103 downto 96) <= dma_resp.data;
    stp_trace(104) <= dma_req_i.request;
    stp_trace(105) <= dma_req_i.read_writen;
    stp_trace(106) <= dma_req_i.io_cycle;
    stp_trace(107) <= dma_resp.rack;
    stp_trace(108) <= dma_resp.dack;
    stp_trace(109) <= c128_stopped;
    stp_trace(110) <= mirror_dma_active;
    stp_trace(111) <= vdc_recover;
    stp_trace(116 downto 112) <=
        std_logic_vector(to_unsigned(t_mem_state'pos(mem_state), 5));
    stp_trace(121 downto 117) <= cia1_icr_flags;
    stp_trace(126 downto 122) <= cia1_icr_mask;
    stp_trace(127) <= dd00_hit;

    trace_out <= stp_trace_q;
    p_stp_trace : process(clock)
    begin
        if rising_edge(clock) then
            stp_trace_q <= stp_trace;
        end if;
    end process;

    cpu_rdy_in  <= '0' when host_owned = '0' else
                   '1' when running_i = '0' or mem_access = '0' else
                   rdy_q;

    cpu_d_in_mux <= select_byte(fetch_cache_data_q, unsigned(cpu_addr(1 downto 0)))
                    when fetch_bypass = '1' else cpu_d_in;

    cpu_step <= cpu_ce and cpu_rdy_in;

    -- Where a sequential prediction may not be trusted: the I/O block, the
    -- page holding the MMU window, the CPU-port page, a 2K crossing (the
    -- physical tag of the last fetch no longer applies) and any zero-page
    -- or stack relocation (translation is then not uniform inside a page).
    mmu_reloc <= '1' when c128_mmu_regs(7) /= X"00" or c128_mmu_regs(9) /= X"01" or
                          c128_mmu_regs(8)(3 downto 0) /= "0000" or
                          c128_mmu_regs(10)(3 downto 0) /= "0000"
                 else '0';
    pred_page_ok <= '1' when pred_addr(10 downto 0) /= 0 and
                             pred_addr(15 downto 11) /= "11010" and
                             pred_addr(15 downto 11) /= "11011" and
                             pred_addr(15 downto 11) /= "11111" and
                             pred_addr(15 downto 11) /= "00000" and
                             mmu_reloc = '0'
                    else '0';

    -- Hold off a C64-mode CIA1 ($DCxx) I/O read while the post-write settle
    -- timer is still running, so the just-selected keyboard column has time to
    -- settle before it is sampled.
    cia_settle_block <= '1' when c64_mode = '1' and io_req_valid = '1' and
                                 io_req_rw = '1' and io_req_io = '1' and
                                 io_req_addr = X"DC01" and
                                 io_settle_cnt /= 0
                        else '0';

    running    <= running_i;
    heartbeat  <= std_logic(tick_count(20));
    halted     <= running_i and not cpu_rdy_out;
    c64_slow_d011_rmw_intent <= cpu_d011_rmw_active and c64_mode and
                                 slow_mode and running_i;
    c64_slow_io_read_intent <= '1' when
        cpu_abs_read_active = '1' and c64_mode = '1' and slow_mode = '1' and
        running_i = '1' and
        is_io_address(X"00" & cpu_abs_read_addr, mmu_cr, c64_mode, port_map) and
        not scpu_io_internal(X"00" & cpu_abs_read_addr)
        else '0';
    c64_slow_cpu_step <= c64_slow_cpu_step_q;
    c64_slow_rdy_block <= c64_slow_rdy_block_q;
    c64_slow_ba_block  <= c64_slow_ba_block_q;

    p_slow_block_debug: process(clock)
    begin
        if rising_edge(clock) then
            if reset = '1' or soft_reset = '1' or enable = '0' then
                c64_slow_cpu_step_q <= '0';
                c64_slow_rdy_block_q <= '0';
                c64_slow_ba_block_q  <= '0';
            else
                c64_slow_cpu_step_q <= c64_mode and slow_mode and cpu_step;
                c64_slow_rdy_block_q <= host_owned and slow_mode and ce_src and
                                        not cpu_rdy_in;
                c64_slow_ba_block_q <= host_owned and slow_mode and ce_src and
                                       cpu_rdy_in and not ba and cpu_we;
            end if;
        end if;
    end process;
    -- Debug observation ports. The BRK/bank traps that used to override these
    -- (and halt the CPU via brk_trapped) are gone: they fired during normal
    -- operation, froze the core, and sat on the critical path into
    -- last_brk_addr. Simulation does the same job with full instruction
    -- context -- see fpga/scpu128/vhdl_sim.
    debug_addr <= acc_addr;
    debug_sp   <= cpu_debug_sp;
    debug_opfetch <= '1' when mem_state = state_ready and
                              pending_opfetch = '1' else '0';
    -- Slots 3/4 and E are a rate-readable interrupt diagnostic. Firmware did not
    -- consume the old live DIN/DOUT/IR values, while these counters separate
    -- a missing source, a masked IRQ, NMI traffic and an interrupt-entry storm.
    debug_din  <= std_logic_vector(dbg_irq_edges);
    debug_dout <= std_logic_vector(dbg_all_vectors) & dbg_irq_sync;
    debug_flags <= cpu_mlb & acc_vpb & acc_vda & acc_vpa &
                   acc_we & (running_i and not cpu_rdy_out) &
                   std_logic(tick_count(20)) & running_i;
    debug_reset_vector_l <= cpu_debug_pc(7 downto 0);
    debug_reset_vector_h <= cpu_debug_pc(15 downto 8);
    -- Keep the existing register map, but expose counters with a positive
    -- control instead of the reset-vector probe whose capture never fired.
    -- Temporary C64 freeze telemetry. Entry count distinguishes a repeated
    -- interrupt storm from one handler that never completes; progress names
    -- the last instruction reached in the stock $FF48 prologue.
    debug_first0_l    <= std_logic_vector(dbg_irq_entries);
    debug_first0_h    <= dbg_irq_progress;
    -- IEC ACTIVITY, so firmware can DEFER THE VDC HAND-OFF.
    --
    -- iec_active_out is wired to 'open' at the top level here, so the
    -- firmware has never been able to see IEC activity - while the
    -- hand-off it is supposed to gate STOPS THE HOST for tens of
    -- milliseconds. Land one of those inside a JiffyDOS byte and the
    -- transfer is destroyed: corrupt DIRECTORY, phantom FILE NOT FOUND,
    -- gibberish from a bare @. The old repo routed this to a status bit
    -- and gated on it; the gate exists here, the signal never arrived.
    --
    -- Carried on the debug mux rather than FW_STATUS because that path
    -- already crosses into the bridge's clock domain and meets timing;
    -- a fresh crossing cost 0.6 ns and failed every seed earlier tonight.
    -- b7 iec_slow, b6 slow_mode, b5 turbo. Restore boot_bank when done.
    -- BIT 7 IS iec_slow AND FIRMWARE DEPENDS ON IT. iec_busy() in main.c
    -- reads this selector to decide whether a VDC hand-off is safe, because a
    -- hand-off stops the host for tens of milliseconds and JiffyDOS is a
    -- cycle-counted protocol on CIA2. The $D011 counter work overwrote this
    -- with a diagnostic; once that counter was gated off it read a constant
    -- zero, so the firmware stopped deferring and every JiffyDOS transfer had
    -- hand-offs landing inside its bytes. Do not repurpose this selector.
    debug_first0_data <= iec_slow & slow_mode & turbo & "00000";
    -- b7 bootmap_enabled, b6 hwregs_enabled, LIVE.
    -- BORROWED for the bitmap-write counter (selector $B). It normally
    -- carries bootmap_enabled & hwregs_enabled & boot_hits, which is
    -- boot-time state we are not chasing.
    --
    -- This is the control for the matrix counters. dbg_wr_1c (before the
    -- mirror gate) and dbg_mir_1c (after it) BOTH sat at 11 and static
    -- through a GRAPHIC 1,1 - so the gate rejects nothing and the matrix at
    -- $1C00-$1FE7 is simply never written. But the bitmap at $2000-$3FFF
    -- demonstrably clears on screen and is counted by the same mechanism a
    -- few lines away. If this climbs while those two do not, the counters
    -- are placed correctly and the matrix genuinely never gets written.
    debug_first1_l <= cpu_debug_sp(7 downto 0);
    debug_first1_h <= cpu_debug_ir;
    -- CPU microstate, whether the mirror queue ever blocked this run, and
    -- current queue occupancy. These are all registered observations.
    debug_first1_data <= cpu_debug_state & dbg_mq_wait_seen &
                         std_logic_vector(mq_count);
    debug_read_count <= std_logic_vector(dbg_irq_vectors);
    debug_fetch_snapshot <= dbg_md_snapshot when g_md_trace_test else
                            dbg_bad_fetch_snapshot;
    -- DMA handshake diagnostic, readable on the firmware's bottom debug row.
    --   bit 7 : c128_stopped        (master is holding the host off)
    --   bit 6 : vdc_recover         (VDC recovery gap in progress)
    --   bit 5 : seen_dack           (a DMA read has EVER completed)
    --   bit 4 : seen_rack           (a DMA cycle has EVER been accepted)
    --   bit 3 : dma_req_i.request   (a request is being asserted right now)
    --   bits 2-0 : mem_state
    --      0 idle  1 private_wait  2 private_read  3 req
    --      4 wait  5 dma_req       6 dma_wait      7 ready
    --
    -- Reading it: stuck at x5 with bit 3 set and bit 4 clear means the master
    -- never accepts the cycle. x6 means it was accepted but no data came back.
    -- Bit 4 set with bit 5 clear means writes work and reads do not.
    debug_extra <= c128_stopped & vdc_recover & seen_dack & seen_rack &
                    dma_req_i.request &
                    std_logic_vector(to_unsigned(
                        t_mem_state'pos(mem_state) mod 8, 3));

    c64_mode_out   <= c64_mode;
    iec_active_out <= '0' when iec_hold = 0 else '1';
    rom_slow_active <= sys_1mhz;
    -- HOLD 1 MHz FOR THE WHOLE 50 ms, not 1 ms.
    --
    -- This was iec_hold > 49000 -- one millisecond after the last CIA2
    -- access -- and that is shorter than the gap a caller leaves between
    -- byte reads while it does anything at all with the data.
    --
    -- Measured exactly. A tight loop reading the directory
    --     GET#1,A$ : N=N+1 : PRINT"."; : IF ST=0 THEN 30
    -- returns all 704 bytes with ST=64 and no loss, screen on. DIRECTORY
    -- and the wedge's @$ both stop after the header line -- and the only
    -- difference is that they parse a link pointer, convert a line number
    -- to decimal, format and print a whole line, and scroll, between
    -- reads. That takes well over a millisecond, so iec_slow deasserted
    -- MID-TRANSFER, the shadow jumped back to ~7.4x, and the next byte was
    -- sampled at the wrong speed.
    --
    -- The reference implementation holds an armed IEC edge for 100 ms.
    -- Using the same window as iec_active_out gives 50 ms, which covers any
    -- inter-byte formatting gap while still returning to full speed
    -- promptly once the drive is genuinely idle.
    iec_slow <= '1' when iec_hold /= 0 else '0';

    -- IEC WATCHDOG, in its own process so the comparison stays off the state
    -- machine's critical path.
    --
    -- $DD00 bits: 1-0 VIC BANK, 2 RS-232 TXD, 3 ATN out, 4 CLK out,
    -- 5 DATA out, 6 CLK in, 7 DATA in.
    --
    -- A READ is how the serial routines sample CLK and DATA in, so it always
    -- counts. A WRITE counts only when it actually moves an IEC output (bits
    -- 5-3); one that only touches the bank bits beside them is a VIC bank
    -- switch and is ignored, so games do not get slowed for it.
    -- Latch boot milestones at the fetch itself. Own process, off every
    -- critical path -- inline logic in a hot path has cost three builds.
    -- BANK-AGNOSTIC. Our design does NOT use the real SuperCPU memory map:
    -- bank $00's ROM windows and bank $01 are served from the writable ROM
    -- shadow, and nothing here maps banks $F8/$F9 at all. Matching codex's
    -- real-hardware bank numbers meant these could never fire, and the
    -- resulting RAW 00 said nothing about the machine.
    --
    -- So match the 16-bit address and RECORD the bank we actually saw, which
    -- also tells us where our implementation runs this code.
    p_boot_hits: process(clock)
    begin
        if rising_edge(clock) then
            if acc_opfetch = '1' and running_i = '1' then
                -- Positive control, and the first-fetch bank capture.
                if boot_hits(5) = '0' then
                    boot_hits(5) <= '1';
                    boot_bank <= acc_addr(23 downto 16);
                end if;

                case acc_addr(15 downto 0) is
                when X"01A2" =>                  -- LDA $D20C, the gate read
                    boot_hits(0) <= '1';
                when X"01BA" =>                  -- taken when $D20C was NONZERO
                    boot_hits(4) <= '1';
                when X"01E0" =>                  -- 40-column animation selected
                    boot_hits(1) <= '1';
                when X"DA00" =>                  -- 80-column image selected
                    boot_hits(3) <= '1';
                when X"1400" =>                  -- 40-column program executing
                    boot_hits(2) <= '1';
                when others =>
                    null;
                end case;
            end if;

            -- CLEAR ON SOFT RESET AND ON DISABLE TOO, not just global reset.
            --
            -- Sticky bits that survive a core restart make every repeat test
            -- invalid: a bit set on one run still reads set on the next, so a
            -- later ELF download or core reset would show stale results unless
            -- the FPGA were reprogrammed between attempts. Codex caught this.
            if reset = '1' or soft_reset = '1' or enable = '0' then
                boot_hits <= "000000";
                boot_bank <= X"AA";              -- distinct from a real bank
            end if;
        end if;
    end process;

    p_iec_watch: process(clock)
    begin
        if rising_edge(clock) then
            if reset = '1' or soft_reset = '1' or enable = '0' then
                iec_hold  <= (others => '0');
                last_dd00 <= X"FF";
            else
            -- 250 ms, up from 50 ms -- and 50 ms was the 16-bit CEILING,
            -- not a chosen value. See the widened declaration.
            --
            -- MEASURED: a small file now LOADs, but LOAD"$",8 gives a few
            -- directory lines and then the PI symbol forever. Pi is screen
            -- code $5E: we are reading $FF over and over, which on the IEC is
            -- an IDLE BUS -- CLK and DATA both released, nobody driving. The
            -- drive stopped talking and we kept reading idle as data.
            --
            -- With $DD00 = $FF bit 6 is set, so $E569's ASL sets N and the BPL
            -- at $E450 falls straight through every time. That is why it
            -- scrolls instead of hanging.
            --
            -- A file streams continuously and never hits a gap. A directory
            -- makes the drive stop between sectors to read the BAM and
            -- directory blocks. If that pause outlasts the hold, the shadow
            -- returns to ~7.4x, mishandles the resume handshake, and the drive
            -- times out and releases the bus.
            --
            -- COST: any $DD00 READ arms this, and $DD00 also carries VIC bank
            -- select, so a program reading it drops to 1 MHz for a quarter
            -- second. That was already true at 50 ms; this is five times
            -- longer. If C64 games slow noticeably the answer is a smarter
            -- trigger -- arm on CLK/DATA transitions rather than any access --
            -- not a shorter window.
            if dd00_hit = '1' then
                if dd00_read = '1' or
                   dd00_data(5 downto 3) /= last_dd00(5 downto 3) then
                    iec_hold <= to_unsigned(250000, iec_hold'length);
                end if;

                if dd00_read = '0' then
                    last_dd00 <= dd00_data;
                end if;
            elsif phi2_tick = '1' and iec_hold /= 0 then
                iec_hold <= iec_hold - 1;
            end if;

            end if;
        end if;
    end process;

    charrom_map <= mmu_cr(0) and not mmu_cr(4) and not mmu_cr(5);

    dirty_lo <= vdc_dirty_snap(7 downto 0);
    dirty_hi <= vdc_dirty_snap(15 downto 8);
    vdcq_data <= vdcq_data_i;
    vdcq_we   <= vdcq_we_i;
    dirty_busy <= '1' when dirty_scan_state /= dirty_idle else '0';
    dirty_done <= dirty_done_i;

    -- One M9K replaces the variable-indexed 256-bit register matrix. The
    -- latter synthesized into a large write decoder and group read mux on a
    -- device already near capacity. Port A marks pages from VDC writes; port B
    -- scans and clears one 16-page group for firmware.
    dirty_scan_we_safe <= dirty_scan_we when not
        (dirty_mark_we = '1' and dirty_mark_addr = dirty_scan_addr) else '0';

    i_vdc_dirty: entity work.dpram
    generic map (
        g_width_bits   => 1,
        g_depth_bits   => 8,
        g_read_first_a => false,
        g_read_first_b => true,
        g_storage      => "block" )
    port map (
        a_clock   => clock,
        a_address => dirty_mark_addr,
        a_rdata   => dirty_mark_q,
        a_wdata   => "1",
        a_en      => '1',
        a_we      => dirty_mark_we,
        b_clock   => clock,
        b_address => dirty_scan_addr,
        b_rdata   => dirty_scan_q,
        b_wdata   => "0",
        b_en      => '1',
        b_we      => dirty_scan_we_safe );

    p_dirty_scan: process(clock)
    begin
        if rising_edge(clock) then
            dirty_scan_we <= '0';

            if reset = '1' or soft_reset = '1' or enable = '0' then
                dirty_scan_state <= dirty_idle;
                dirty_scan_page  <= (others => '0');
                dirty_scan_group <= (others => '0');
                dirty_scan_addr  <= (others => '0');
                vdc_dirty_snap   <= (others => '0');
                dirty_done_i     <= '0';
            else
                case dirty_scan_state is
                when dirty_idle =>
                    if dirty_latch = '1' then
                        dirty_scan_group <= dirty_group;
                        dirty_scan_page  <= (others => '0');
                        dirty_scan_addr  <= dirty_group & "0000";
                        vdc_dirty_snap   <= (others => '0');
                        dirty_done_i     <= '0';
                        dirty_scan_state <= dirty_issue;
                    end if;

                when dirty_issue =>
                    -- Allow the block-RAM address register and output to
                    -- settle before sampling the bit.
                    dirty_scan_state <= dirty_wait;

                when dirty_wait =>
                    dirty_scan_state <= dirty_capture;

                when dirty_capture =>
                    vdc_dirty_snap(to_integer(dirty_scan_page)) <= dirty_scan_q(0);
                    dirty_scan_we <= '1';
                    dirty_scan_state <= dirty_clear;

                when dirty_clear =>
                    -- The clear is suppressed combinationally if port A marks
                    -- this same page now. Such a write remains pending for the
                    -- next snapshot instead of being lost in a dual-port
                    -- write collision.
                    if dirty_scan_page = X"F" then
                        -- Sticky until the next request, so firmware cannot
                        -- miss completion while crossing the Nios I/O bridge.
                        dirty_done_i <= '1';
                        dirty_scan_state <= dirty_idle;
                    else
                        dirty_scan_page <= dirty_scan_page + 1;
                        dirty_scan_addr <= dirty_scan_group &
                            (dirty_scan_page + 1);
                        dirty_scan_state <= dirty_wait;
                    end if;
                end case;
            end if;
        end if;
    end process;


    -- Observe the physical IRQ line independently of the CPU. VPB marks every
    -- vector type, so count a VPB falling edge only while synchronized IRQ is
    -- asserted; this excludes the NMI pulses used by the VDC hand-off.
    p_irq_debug: process(clock)
    begin
        if rising_edge(clock) then
            dbg_irq_meta <= irq_n;
            dbg_irq_sync <= dbg_irq_meta;

            if reset = '1' or soft_reset = '1' or enable = '0' then
                dbg_irq_prev <= '1';
                dbg_vpb_prev <= '1';
                dbg_irq_edges <= (others => '0');
                dbg_irq_vectors <= (others => '0');
                dbg_all_vectors <= (others => '0');
            else
                if dbg_irq_prev = '1' and dbg_irq_sync = '0' then
                    dbg_irq_edges <= dbg_irq_edges + 1;
                end if;
                dbg_irq_prev <= dbg_irq_sync;

                if cpu_ce = '1' then
                    if dbg_vpb_prev = '1' and acc_vpb = '0' then
                        dbg_all_vectors <= dbg_all_vectors + 1;
                        if dbg_irq_sync = '0' then
                            dbg_irq_vectors <= dbg_irq_vectors + 1;
                        end if;
                    end if;
                    dbg_vpb_prev <= acc_vpb;
                end if;
            end if;
        end if;
    end process;

    p_irq_prologue_debug: process(clock)
    begin
        if rising_edge(clock) then
            if reset = '1' or soft_reset = '1' or enable = '0' then
                dbg_irq_entries  <= (others => '0');
                dbg_irq_progress <= X"00";
                dbg_mq_wait_seen <= '0';
                dbg_bad_fetch_snapshot <= (others => '0');
                dbg_bad_fetch_valid <= '0';
            else
                if mem_state = state_mirror_enqueue_wait then
                    dbg_mq_wait_seen <= '1';
                end if;

                if cpu_step = '1' and acc_opfetch = '1' and c64_mode = '1' then
                    if acc_addr(15 downto 0) = X"FF48" and
                       cpu_d_in_mux /= X"48" and dbg_bad_fetch_valid = '0'
                    then
                        -- $F6 is what the CPU consumed. $F7 identifies the
                        -- source (1 predicted hit, 2 lookup hit, 3 immediate
                        -- DDR, 4 delayed DDR) and records the transaction
                        -- handshakes. $F8-$FB are the complete word presented
                        -- with the tagged DDR dack. $FC/$FD preserve the P0/P1
                        -- relocation registers. $E8-$EB are the mapped target
                        -- address; $EC-$EF are the address on mem_req_i when
                        -- DDR accepted the tagged request.
                        dbg_bad_fetch_snapshot(7 downto 0) <= cpu_d_in_mux;
                        dbg_bad_fetch_snapshot(15 downto 8) <=
                            '1' & dbg_ff48_source & dbg_ff48_rack_seen &
                            dbg_ff48_dack_seen & mmu_reloc & fetch_bypass;
                        dbg_bad_fetch_snapshot(47 downto 16) <=
                            dbg_ff48_dack_data;
                        dbg_bad_fetch_snapshot(55 downto 48) <=
                            c128_mmu_regs(7);
                        dbg_bad_fetch_snapshot(63 downto 56) <=
                            c128_mmu_regs(9);
                        dbg_bad_fetch_snapshot(71 downto 64) <=
                            std_logic_vector(dbg_ff48_phys(7 downto 0));
                        dbg_bad_fetch_snapshot(79 downto 72) <=
                            std_logic_vector(dbg_ff48_phys(15 downto 8));
                        dbg_bad_fetch_snapshot(87 downto 80) <=
                            std_logic_vector(dbg_ff48_phys(23 downto 16));
                        dbg_bad_fetch_snapshot(95 downto 88) <=
                            "000000" & std_logic_vector(dbg_ff48_phys(25 downto 24));
                        dbg_bad_fetch_snapshot(103 downto 96) <=
                            std_logic_vector(dbg_ff48_rack_addr(7 downto 0));
                        dbg_bad_fetch_snapshot(111 downto 104) <=
                            std_logic_vector(dbg_ff48_rack_addr(15 downto 8));
                        dbg_bad_fetch_snapshot(119 downto 112) <=
                            std_logic_vector(dbg_ff48_rack_addr(23 downto 16));
                        dbg_bad_fetch_snapshot(127 downto 120) <=
                            "000000" & std_logic_vector(dbg_ff48_rack_addr(25 downto 24));
                        dbg_bad_fetch_valid <= '1';
                    end if;

                    case acc_addr(15 downto 0) is
                    when X"FF48" =>
                        dbg_irq_entries <= dbg_irq_entries + 1;
                        dbg_irq_progress <= X"01";
                    when X"FF49" => dbg_irq_progress <= X"02";
                    when X"FF4A" => dbg_irq_progress <= X"03";
                    when X"FF4B" => dbg_irq_progress <= X"04";
                    when X"FF4C" => dbg_irq_progress <= X"05";
                    when X"FF4D" => dbg_irq_progress <= X"06";
                    when X"FF4E" => dbg_irq_progress <= X"07";
                    when X"FF51" => dbg_irq_progress <= X"08";
                    when X"FF53" => dbg_irq_progress <= X"09";
                    when X"FF55" => dbg_irq_progress <= X"E0";
                    when X"FF58" => dbg_irq_progress <= X"0A";
                    when X"FF60" => dbg_irq_progress <= X"0B";
                    when others => null;
                    end case;
                end if;
            end if;
        end if;
    end process;

    -- Metal Dust copies its viewer font from $3500 to $3000 and then shifts it
    -- through $3100/$3900. Capture one representative byte without stopping
    -- the CPU or touching shadow RAM. Bit 7 freezes the first complete chain.
    g_md_viewer_debug: if g_md_trace_test generate
    p_md_viewer_debug: process(clock)
    begin
        if rising_edge(clock) then
            if reset = '1' or soft_reset = '1' or enable = '0' then
                dbg_md_snapshot <= (others => '0');
                dbg_md_active <= '0';
            elsif c64_mode = '1' and mem_state = state_ready and
                  rdy_q = '1'
            then
                -- Observe completed, registered transactions. Tapping the
                -- live CPU address/data cone here costs timing on its already
                -- marginal 16 ns path.
                if dbg_md_active = '0' and pending_read = '1' and
                   pending_cpu_addr(15 downto 0) = X"3508" and
                   (g_md_trace_test or cpu_d_in = X"18")
                then
                    dbg_md_active <= '1';
                    dbg_md_snapshot(0) <= '1';
                    dbg_md_snapshot(15 downto 8) <=
                        pending_cpu_addr(23 downto 16);
                    dbg_md_snapshot(23 downto 16) <= cpu_d_in;
                end if;

                if dbg_md_active = '1' and dbg_md_snapshot(7) = '0' then
                    if pending_read = '1' then
                        case pending_cpu_addr(15 downto 0) is
                        when X"3008" =>
                            if dbg_md_snapshot(2) = '0' then
                                dbg_md_snapshot(2) <= '1';
                                dbg_md_snapshot(47 downto 40) <=
                                    pending_cpu_addr(23 downto 16);
                                dbg_md_snapshot(55 downto 48) <= cpu_d_in;
                            end if;
                        when X"3108" =>
                            if dbg_md_snapshot(3) = '0' then
                                dbg_md_snapshot(3) <= '1';
                                dbg_md_snapshot(63 downto 56) <=
                                    pending_cpu_addr(23 downto 16);
                                dbg_md_snapshot(71 downto 64) <= cpu_d_in;
                            end if;
                        when others => null;
                        end case;
                    else
                        case pending_cpu_addr(15 downto 0) is
                        when X"3008" =>
                            if dbg_md_snapshot(1) = '0' then
                                dbg_md_snapshot(1) <= '1';
                                dbg_md_snapshot(31 downto 24) <=
                                    pending_cpu_addr(23 downto 16);
                                dbg_md_snapshot(39 downto 32) <= pending_wdata;
                            end if;
                        when X"3908" =>
                            if dbg_md_snapshot(4) = '0' then
                                dbg_md_snapshot(4) <= '1';
                                dbg_md_snapshot(79 downto 72) <=
                                    pending_cpu_addr(23 downto 16);
                                dbg_md_snapshot(87 downto 80) <= pending_wdata;
                            end if;
                        when X"3108" =>
                            dbg_md_snapshot(5) <= '1';
                            dbg_md_snapshot(7) <= '1';
                            dbg_md_snapshot(95 downto 88) <=
                                pending_cpu_addr(23 downto 16);
                            dbg_md_snapshot(103 downto 96) <= pending_wdata;
                        when others => null;
                        end case;
                    end if;
                end if;
            end if;
        end if;
    end process;
    end generate;

    -- Cycle-attribution counters. These are deliberately outside the memory
    -- FSM so they cannot alter request timing. The snapshot is coherent: one
    -- pulse captures all ten values and starts the next window.
    p_perf_debug: process(clock)
    begin
        if rising_edge(clock) then
            if reset = '1' or soft_reset = '1' or enable = '0' then
                perf_live <= (others => (others => '0'));
                perf_snap <= (others => (others => '0'));
            elsif perf_latch = '1' then
                perf_snap <= perf_live;
                perf_live <= (others => (others => '0'));
            elsif running_i = '1' then
                perf_live(c_perf_total) <= perf_live(c_perf_total) + 1;

                if cpu_ce = '1' then
                    perf_live(c_perf_ce) <= perf_live(c_perf_ce) + 1;
                end if;
                if mem_state = state_idle and
                   (mem_read = '1' or mem_write = '1')
                then
                    perf_live(c_perf_access) <= perf_live(c_perf_access) + 1;
                end if;
                if mem_state = state_fetch_lookup or mem_state = state_req then
                    perf_live(c_perf_req) <= perf_live(c_perf_req) + 1;
                end if;
                if mem_state = state_wait then
                    perf_live(c_perf_dack) <= perf_live(c_perf_dack) + 1;
                end if;
                if mem_state = state_ready then
                    perf_live(c_perf_ready) <= perf_live(c_perf_ready) + 1;
                end if;
                if (mem_state = state_write_complete and pending_mirror = '1') or
                   (mem_state = state_dma_req and mirror_dma_active = '1')
                then
                    perf_live(c_perf_mirror) <= perf_live(c_perf_mirror) + 1;
                end if;
                if mem_state = state_idle and
                   mem_read = '0' and mem_write = '0'
                then
                    perf_live(c_perf_idle) <= perf_live(c_perf_idle) + 1;
                end if;
                if mem_state = state_fetch_lookup then
                    perf_live(c_perf_fetch) <= perf_live(c_perf_fetch) + 1;
                end if;
                if fetch_hit_pulse = '1' then
                    perf_live(c_perf_hit) <= perf_live(c_perf_hit) + 1;
                end if;

                -- SPLIT THE TWO DMA STATES. W measured ~120 clocks, about two
                -- host periods, where an 8502's io access is one cycle - so the
                -- extra cycle is INSIDE these states, not on either side of
                -- them. Both phase theories (refresh release, prepare_dma
                -- arbitration) were killed by scpu64test, so measure which
                -- state actually holds it:
                --   bits 15:0  worst time in state_dma_req  = unaccepted
                --   bits 31:16 worst time in state_dma_wait = accepted but slow
                if mem_state = state_dma_req and mirror_dma_active = '0' then
                    if io_dma_timer /= X"FFFF" then
                        io_dma_timer <= io_dma_timer + 1;
                    end if;
                elsif io_dma_timer /= 0 then
                    if io_dma_timer > perf_live(c_perf_iodma)(15 downto 0) then
                        perf_live(c_perf_iodma)(15 downto 0) <= io_dma_timer;
                    end if;
                    io_dma_timer <= (others => '0');
                end if;

                if mem_state = state_dma_wait and mirror_dma_active = '0' then
                    if io_wait_timer /= X"FFFF" then
                        io_wait_timer <= io_wait_timer + 1;
                    end if;
                elsif io_wait_timer /= 0 then
                    if io_wait_timer > perf_live(c_perf_iodma)(31 downto 16) then
                        perf_live(c_perf_iodma)(31 downto 16) <= io_wait_timer;
                    end if;
                    io_wait_timer <= (others => '0');
                end if;
            end if;
        end if;
    end process;
    mem_req <= mem_req_i;
    dma_req <= dma_req_i;

    i_private_ram: entity work.spram
    generic map (
        g_width_bits => 8,
        g_depth_bits => 9,
        g_read_first => false,
        g_storage => "M9K" )
    port map (
        clock => clock,
        address => private_addr,
        rdata => private_rdata,
        wdata => private_wdata,
        en => private_en,
        we => private_we );

    i_cpu: entity work.P65C816
    port map (
        CLK     => clock,
        RST_N   => cpu_reset_n,
        CE      => cpu_ce,

        RDY_IN  => cpu_rdy_in,
        NMI_N   => nmi_n,
        IRQ_N   => cpu_irq_n,
        ABORT_N => '1',
        D_IN    => cpu_d_in_mux,
        D_OUT   => cpu_d_out,
        A_OUT   => cpu_addr,
        WE      => cpu_we,
        RDY_OUT => cpu_rdy_out,
        VPA     => cpu_vpa,
        VDA     => cpu_vda,
        MLB     => cpu_mlb,
        VPB     => cpu_vpb,
        OPFETCH => cpu_opfetch,
        DEBUG_IR => cpu_debug_ir,
        DEBUG_PC => cpu_debug_pc,
        DEBUG_SP => cpu_debug_sp,
        DEBUG_PCLOAD_MODE => cpu_debug_pcload_mode,
        DEBUG_PCLOAD_PC => cpu_debug_pcload_pc,
        DEBUG_PCLOAD_DIN => cpu_debug_pcload_din,
        DEBUG_PCLOAD_DR => cpu_debug_pcload_dr,
        DEBUG_PREV_PCLOAD_MODE => cpu_debug_prev_pcload_mode,
        DEBUG_PREV_PCLOAD_PC => cpu_debug_prev_pcload_pc,
        DEBUG_PREV_PCLOAD_IR => cpu_debug_prev_pcload_ir,
        DEBUG_PREV_PCLOAD_SRC_PC => cpu_debug_prev_pcload_src_pc,
        DEBUG_STATE => cpu_debug_state,
        D011_RMW_ACTIVE => cpu_d011_rmw_active,
        ABS_READ_ACTIVE => cpu_abs_read_active,
        ABS_READ_ADDR => cpu_abs_read_addr );

    -- Capture the shared-memory return bus every cycle. Completion states use
    -- this registered copy one clock after dack, keeping the global arbiter and
    -- DDR controller out of the CPU/VDC destination registers' timing paths.
    p_mem_resp_data: process(clock)
    begin
        if rising_edge(clock) then
            mem_resp_data_q <= mem_resp.data;
        end if;
    end process;

    g_direct_access: if not g_register_access generate
        acc_addr    <= cpu_addr;
        acc_d_out   <= cpu_d_out;
        acc_read    <= mem_read;
        acc_write   <= mem_write;
        acc_vpa     <= cpu_vpa;
        acc_vda     <= cpu_vda;
        acc_vpb     <= cpu_vpb;
        acc_opfetch <= cpu_opfetch;
        acc_we      <= cpu_we;
        acc_valid   <= '1';
    end generate;

    g_registered_access: if g_register_access generate
        p_access: process(clock)
        begin
            if rising_edge(clock) then
                acc_addr    <= cpu_addr;
                acc_d_out   <= cpu_d_out;
                acc_read    <= mem_read;
                acc_write   <= mem_write;
                acc_vpa     <= cpu_vpa;
                acc_vda     <= cpu_vda;
                acc_vpb     <= cpu_vpb;
                acc_opfetch <= cpu_opfetch;
                acc_we      <= cpu_we;
                -- An internal cycle steps the CPU without leaving state_idle,
                -- so the copy is only good if the CPU did not move just now.
                acc_valid   <= mem_access and not cpu_step;
                if mem_state /= state_idle then
                    acc_valid <= '0';
                end if;
            end if;
        end process;
    end generate;

    p_fetch_cache_ram: process(clock)
    begin
        if rising_edge(clock) then
            -- SPECULATIVE LOOKUP. Read the line the CPU is addressing NOW, every
            -- clock, straight from the address bus: every mapping that feeds
            -- the fetch cache is 64K-aligned, so index bits 10..2 are the same
            -- before and after translation. The line is then already in q when
            -- state_fetch_lookup opens, and a hit is ready two clocks after the
            -- CPU presented the address - on a paced Turbo enable - where
            -- the registered index cost a third and fourth clock (measured:
            -- 4 clocks per hit, 75% of all accesses).
            if cpu_step = '1' or
               (g_register_access and mem_state = state_idle and acc_valid = '0')
            then
                -- The CPU is moving on: read the predicted next line, so a
                -- sequential fetch can be confirmed in the very next clock.
                -- (With g_register_access that clock reads it once more: the
                -- copy of the address used below is only valid after it.)
                fetch_cache_data_q <= fetch_cache_data_ram(to_integer(pred_addr(10 downto 2)));
                fetch_cache_tag_q <= fetch_cache_tag_ram(to_integer(pred_addr(10 downto 2)));
            else
                fetch_cache_data_q <= fetch_cache_data_ram(to_integer(unsigned(acc_addr(10 downto 2))));
                fetch_cache_tag_q <= fetch_cache_tag_ram(to_integer(unsigned(acc_addr(10 downto 2))));
            end if;
            pred_read_q <= cpu_step;
            pred_valid_bit_q <= fetch_cache_valid(to_integer(pred_addr(10 downto 2)));

            if fetch_cache_fill_we = '1' then
                fetch_cache_data_ram(to_integer(fetch_cache_fill_index)) <= fetch_cache_fill_data;
                fetch_cache_tag_ram(to_integer(fetch_cache_fill_index)) <= fetch_cache_fill_tag;
            end if;
        end if;
    end process;

    p_fetch_cache_valid: process(clock)
    begin
        if rising_edge(clock) then
            if reset = '1' or soft_reset = '1' or enable = '0' then
                fetch_cache_valid <= (others => '0');
            elsif fetch_valid_flush_req = '1' then
                fetch_cache_valid <= (others => '0');
            else
                if fetch_cache_fill_we = '1' then
                    fetch_cache_valid(to_integer(fetch_cache_fill_index)) <= '1';
                end if;
                if fetch_valid_inv_req = '1' then
                    fetch_cache_valid(to_integer(fetch_valid_inv_index)) <= '0';
                end if;
            end if;
        end if;
    end process;

    process(clock)
        variable next_addr : unsigned(25 downto 0);
        variable data_byte : std_logic_vector(7 downto 0);
        variable invalidate_fetch : boolean;
        variable invalidate_fetch_index : t_fetch_cache_index;
        variable flush_fetch : boolean;
        variable mirror_addr : unsigned(15 downto 0);
        variable mirror_uio  : std_logic;
        variable mq_push : boolean;
        variable mq_pop  : boolean;
        variable combine_touched : boolean;
        variable mirror_accepted : boolean;
        variable mirror_barrier_wait : boolean;
        variable interrupt_icr_ack : boolean;
        -- Set when a $D601 read has to come from the capture buffer rather than
        -- from a register. Assigned false immediately before the register case
        -- below, so it only ever means "this access, right now".
        variable vdc_data_read : boolean;
        variable vdc_next_address : unsigned(15 downto 0);
    begin
        if rising_edge(clock) then
            invalidate_fetch := false;
            mq_push := false;
            mq_pop  := false;
            combine_touched := false;
            mirror_accepted := false;
            mirror_barrier_wait := false;
            invalidate_fetch_index := (others => '0');
            flush_fetch := false;
            -- A CIA ICR read ($DC0D/$DD0D) is also its interrupt acknowledge, so
            -- when an interrupt handler reads it we take the physical-I/O path and
            -- clear the flag. This must only happen when the CIA is GENUINELY
            -- mapped: on the real C64 PLA $D000-$DFFF reaches the CIA only with
            -- I/O visible (CHAREN=1 and (HIRAM or LORAM)=1). With I/O banked to
            -- RAM ($01=$34) or CHAREN-masked to char-ROM, the CIA is not the
            -- backing at all, so an ordinary data read (e.g. a decruncher's
            -- LDA $DD00,X walking packed source under $DD0D) must stay RAM and
            -- must NOT acknowledge the CIA. Gate on that visibility: $01=$34 reads
            -- RAM with no ack, $01=$35 still reads+acks the physical CIA.
            -- (interrupt_icr_ack bank-out defect, 3c73576.) The addresses are
            -- already bank-0 $Dxxx, so the PLA I/O test reduces to the port bits
            -- CHAREN & (HIRAM|LORAM); inline them rather than call is_io_address()
            -- (whose extra address decode landed on the read-classification
            -- critical path and cost timing).
            interrupt_icr_ack := acc_read = '1' and
                                 c64_mode = '1' and
                                 acc_addr(23 downto 16) = X"00" and
                                 port_map(2) = '1' and
                                 (port_map(1) = '1' or port_map(0) = '1') and
                                 ((acc_addr(15 downto 0) = X"DC0D" and
                                   irq_n = '0') or
                                  (acc_addr(15 downto 0) = X"DD0D" and
                                   nmi_n = '0'));
            mem_req_i <= c_mem_req_32_init;
            mem_req_i.tag <= g_mem_tag;
            mem_req_i.read_writen <= '1';
            mem_req_i.byte_en <= "1111";
            private_en <= '0';
            private_we <= '0';
            fetch_valid_flush_req <= '0';
            fetch_valid_inv_req <= '0';
            dd00_hit   <= '0';
            dirty_mark_we <= '0';
            fetch_hit_pulse <= '0';
            vdcq_we_i <= '0';
            if vdcq_pend_valid = '1' then
                vdcq_data_i <= vdcq_pend_data;
                vdcq_we_i <= '1';
                vdcq_pend_valid <= '0';
            end if;

            if reset = '1' or soft_reset = '1' or enable = '0' then
                mem_state <= state_idle;
                vdcq_we_i <= '0';
                vdcq_pend_valid <= '0';
                pending_mirror <= '0';
                mirror_dma_active <= '0';
                mq_head <= (others => '0');
                mq_tail <= (others => '0');
                mq_count <= (others => '0');
                mirror_combine_valid <= '0';
                mirror_combine_age <= (others => '0');
                mirror_post_active <= '0';
                io_req_valid <= '0';
                io_req_active <= '0';
                mirror_phase <= "00";
                rdy_q <= '0';
                fetch_bypass <= '0';
                fetch_upd_pending <= '0';
                pred_valid <= '0';
                stall_cnt <= (others => '0');
                vic_bmm <= '0';
                c64_vic_d011 <= "0011011";
                dbg_wr_1c  <= (others => '0');
                dbg_uio_cnt <= (others => '0');
                dbg_map_d   <= (others => '0');
                dbg_map_any <= (others => '0');
                dbg_d_ram <= (others => '0');
                dbg_d_io  <= (others => '0');
                dbg_mir_1c <= (others => '0');
                dbg_mir_20 <= (others => '0');
                dbg_jiffy_seen   <= '0';
                dbg_jiffy_a4     <= (others => '0');
                dbg_payload_seen <= '0';
                dbg_payload_data <= (others => '0');
                dbg_payload_a4   <= (others => '0');
                dbg_icr_recover  <= (others => '0');
                dma_req_i <= c_dma_req_init;
                vdc_recover <= '0';
                seen_rack <= '0';
                seen_dack <= '0';
                pending_addr <= (others => '0');
                pending_cpu_addr <= (others => '0');
                pending_low <= (others => '0');
                pending_read <= '1';
                pending_wdata <= X"00";
                pending_dma_io <= '0';
                pending_vpa <= '0';
                pending_opfetch <= '0';
                pending_fetch <= '0';
                dbg_ff48_source <= "000";
                dbg_ff48_source_data <= X"00";
                dbg_ff48_phys <= (others => '0');
                dbg_ff48_rack_addr <= (others => '0');
                dbg_ff48_dack_data <= (others => '0');
                dbg_ff48_rack_seen <= '0';
                dbg_ff48_dack_seen <= '0';
                fetch_cache_rd_index <= (others => '0');
                fetch_cache_lookup_ready <= '0';
                fetch_cache_fill_we <= '0';
                fetch_cache_fill_index <= (others => '0');
                fetch_cache_fill_tag <= (others => '0');
                fetch_cache_fill_data <= (others => '0');
                fetch_valid_flush_req <= '0';
                fetch_valid_inv_req <= '0';
                fetch_valid_inv_index <= (others => '0');
                fetch_mode_q <= '0';
                cpu_d_in <= X"00";
                private_addr <= (others => '0');
                private_wdata <= X"00";
                raster_counter <= (others => '0');
                cia1_timer_div <= (others => '0');
                cia1_serial_div <= (others => '0');
                cia1_serial_pending <= '0';
                cia1_icr_flags <= (others => '0');
                cia1_icr_mask <= (others => '0');
                cia1_cra <= X"00";
                vic_irq_flags <= (others => '0');
                vic_irq_mask <= (others => '0');
                -- Firmware raises host_c64 while SOFT_RESET is asserted. C128
                -- retains the proven bootmap-off warm takeover. A physical C64
                -- starts with CMD's boot overlay enabled so its original $FE00
                -- reset vector executes the complete C64 cold spine; the ROM
                -- retires the overlay itself through $D07E/$D0B6.
                bootmap_enabled <= host_c64;
                hwregs_enabled <= '0';
                c64_mode <= host_c64;
                if host_c64 = '1' then
                    cpu_port_ddr <= X"2F";
                    cpu_port_data <= X"37";
                    optim_reg <= X"C7";
                else
                    cpu_port_ddr <= X"00";
                    cpu_port_data <= X"FF";
                    optim_reg <= X"C1";
                end if;
                port_map <= "111";
                sys_1mhz <= '0';
                soft_1mhz <= '0';
                dos_ext <= '0';
                ramlink <= '0';
                mmu_cr <= X"00";
                c128_mmu_regs <= c_c128_mmu_reset;
                alloc_first_page <= c_alloc_first_page;
                alloc_first_bank <= c_alloc_first_bank;
                alloc_last_page <= c_alloc_last_page;
                alloc_last_bank <= c_alloc_last_bank;
                vdc_selected_register <= (others => '0');
                vdc_registers <= (others => X"00");
                vdc_update_address <= (others => '0');
                vdc_burst_count <= (others => '0');
                vdc_burst_copy <= '0';
            else
                if mem_resp.rack_tag = g_mem_tag and
                   pending_opfetch = '1' and
                   pending_cpu_addr(15 downto 0) = X"FF48"
                then
                    dbg_ff48_rack_addr <= mem_req_i.address;
                    dbg_ff48_rack_seen <= '1';
                end if;

                if mem_resp.dack_tag = g_mem_tag and
                   pending_opfetch = '1' and
                   pending_cpu_addr(15 downto 0) = X"FF48"
                then
                    dbg_ff48_dack_data <= mem_resp.data;
                    dbg_ff48_dack_seen <= '1';
                end if;

                fetch_cache_fill_we <= '0';

                -- DMA REQUEST OWNER. Finish an active request, then give a
                -- pending CPU I/O access priority over queued mirrors. A
                -- request in flight is held until the master racks it,
                -- whatever state the memory FSM is in.
                if mirror_post_active = '1' then
                    if dma_resp.rack = '1' then
                        dma_req_i.request  <= '0';
                        mirror_post_active <= '0';
                        if mirror_post_uio = '1' and mirror_phase /= "10" then
                            -- More of the bank-out/write/bank-in sequence to
                            -- go: keep the post and advance.
                            mirror_phase <= mirror_phase + 1;
                        else
                            mq_pop := true;
                            mirror_dma_active <= '0';
                            mirror_phase      <= "00";
                        end if;
                    end if;
                elsif io_req_active = '1' then
                    null;   -- state_dma_req and state_dma_wait complete it
                -- CPU I/O BEFORE QUEUED MIRRORS, AND NO IEC EMBARGO.
                --
                -- This used to serve mirrors first and hold the queue closed
                -- for 256 us after any $DD00 access, so that no
                -- mirror DMA cycle could land between JiffyDOS's sample
                -- points. That embargo caused a far worse failure than the one
                -- it prevented, and it is why JiffyDOS never worked:
                --
                --   JiffyDOS stores each received byte to RAM -> a mirrored
                --   write -> the queue is 4 deep and cannot drain while
                --   the timer is running -> the fifth write parks the CPU in
                --   state_mirror_enqueue_wait until the embargo expires.
                --
                -- A mirror cycle landing mid-byte costs about one microsecond.
                -- The embargo cost up to 256, inside a protocol whose samples
                -- are 10-11 us apart with no handshake between them. Measured:
                -- @ corrupts its first character, a directory stops partway.
                --
                -- Serving CPU I/O first keeps a pending access from waiting
                -- behind queued mirrors. A mirror already in flight remains
                -- locked until rack so request ownership cannot change inside
                -- a physical bus cycle.
                elsif io_req_valid = '1' and c128_stopped = '1' and
                      cia_settle_block = '0' then
                    dma_req_i.request     <= '1';
                    dma_req_i.read_writen <= io_req_rw;
                    dma_req_i.io_cycle    <= io_req_io;
                    dma_req_i.address     <= io_req_addr;
                    dma_req_i.data        <= io_req_data;
                    io_req_active         <= '1';
                elsif mirror_post_valid = '1' then
                    -- Timed JiffyDOS code writes direct-page and stack RAM
                    -- between $DD00 samples. Launching one of those mirrors
                    -- steals a host cycle from the next sample. Keep the
                    -- writes queued for this one bounded byte; the opening
                    -- $D030 barrier guarantees no mirror was already active.
                    if c128_stopped = '1' and jiffy_critical = '0' then
                        dma_req_i.request     <= '1';
                        dma_req_i.read_writen <= '0';
                        if mirror_post_uio = '1' then
                            dma_req_i.io_cycle <= '0';
                            case mirror_phase is
                            when "00" =>
                                -- Bank every ROM and the I/O block out, so the
                                -- next cycle reaches the RAM the VIC reads.
                                dma_req_i.address <= X"FF00";
                                dma_req_i.data    <= X"3F";
                            when "01" =>
                                dma_req_i.address <= mirror_post_addr;
                                dma_req_i.data    <= mirror_post_data;
                            when others =>
                                -- Put the host back the way the firmware
                                -- parks it, with I/O banked in.
                                dma_req_i.address <= X"FF00";
                                dma_req_i.data    <= X"00";
                            end case;
                        else
                            dma_req_i.io_cycle <= mirror_post_io;
                            dma_req_i.address  <= mirror_post_addr;
                            dma_req_i.data     <= mirror_post_data;
                        end if;
                        mirror_post_active    <= '1';
                        mirror_dma_active     <= '1';
                    else
                        dma_req_i.request <= '0';
                    end if;
                elsif io_req_valid = '1' and cia_settle_block = '0' then
                    if c128_stopped = '1' then
                        dma_req_i.request     <= '1';
                        dma_req_i.read_writen <= io_req_rw;
                        dma_req_i.io_cycle    <= io_req_io;
                        dma_req_i.address     <= io_req_addr;
                        dma_req_i.data        <= io_req_data;
                        io_req_active         <= '1';

                    else
                        dma_req_i.request <= '0';
                    end if;
                else
                    mirror_dma_active <= '0';
                end if;

                -- Host/Nios ownership and personality changes can mutate or
                -- reinterpret shadow memory without a CPU write transaction.
                -- Give those events priority over a fill completing this edge.
                if host_owned = '0' or fetch_flush = '1' or
                   c64_mode /= fetch_mode_q
                then
                    flush_fetch := true;
                end if;
                fetch_mode_q <= c64_mode;

                raster_counter <= raster_counter + 1;

                if dma_resp.rack = '1' then
                    seen_rack <= '1';
                end if;
                if dma_resp.dack = '1' then
                    seen_dack <= '1';
                end if;

                -- One PHI2 period of VDC recovery, then allow the next access.
                if phi2_tick = '1' then
                    vdc_recover <= '0';
                end if;
                if running_i = '1' then
                    if cia1_timer_div = to_unsigned(1041665, cia1_timer_div'length) then
                        cia1_timer_div <= (others => '0');
                        cia1_icr_flags(0) <= '1';
                    else
                        cia1_timer_div <= cia1_timer_div + 1;
                    end if;
                else
                    cia1_timer_div <= (others => '0');
                end if;

                if cia1_serial_pending = '1' then
                    if cia1_serial_div = to_unsigned(2047, cia1_serial_div'length) then
                        cia1_serial_div <= (others => '0');
                        cia1_serial_pending <= '0';
                        cia1_icr_flags(3) <= '1';
                    else
                        cia1_serial_div <= cia1_serial_div + 1;
                    end if;
                end if;

                -- NOTE: a debug trap that halted the CPU on any access outside
                -- bank $00 used to live here. Banks $01 (writable ROM shadow)
                -- and $F8-$FF (SuperCPU ROM) are legitimate targets for the
                -- DOS's 24-bit long addressing, so that trap froze the core
                -- during normal operation. The simulation harness performs the
                -- same check with full instruction context and without
                -- perturbing the design; see fpga/scpu128/vhdl_sim.

                -- CIA1 write->read settle timer. Counted down every clock; a
                -- CIA1 I/O write reloads it below, and a CIA1 read is held off
                -- (cia_settle_block) until it reaches zero.
                if io_settle_cnt /= 0 then
                    io_settle_cnt <= io_settle_cnt - 1;
                end if;

                case mem_state is
                when state_idle =>
                    fetch_bypass <= '0';
                    if g_register_access and acc_valid = '0' then
                        -- The copy is not ready yet, but a predicted hit can be
                        -- confirmed from registers alone; it is the same test
                        -- and result as PREDICTED HIT below. pred_page_ok keeps
                        -- it away from everything decoded ahead of that.
                        -- The rest may load regardless: if this is not a hit,
                        -- the full decode writes it again next clock.
                        pending_addr <= pred_phys_tag & pred_addr(10 downto 0);
                        pending_cpu_addr <= std_logic_vector(pred_addr);
                        pending_low <= pred_addr(1 downto 0);
                        pending_read <= '1';
                        pending_vpa <= cpu_vpa;
                        pending_opfetch <= cpu_opfetch;
                        pending_mirror <= '0';
                        pending_dma_io <= '0';
                        pending_fetch <= '1';
                        if mem_read = '1' and
                           pred_valid = '1' and pred_read_q = '1' and
                           pred_page_ok = '1' and fetch_bypass = '1' and
                           unsigned(cpu_addr) = pred_addr and
                           pred_valid_bit_q = '1' and
                           fetch_cache_tag_q = pred_phys_tag
                        then
                            fetch_hit_pulse <= '1';
                            rdy_q <= '1';
                            fetch_bypass <= '1';
                            pred_addr <= pred_addr + 1;
                            mem_state <= state_ready;
                        end if;
                    else
                    if jiffy_critical = '1' then
                        dbg_jiffy_seen <= '1';
                    end if;
                    -- A write that can change the memory map (MMU window,
                    -- I/O block incl. the MMU and SuperCPU registers, CPU
                    -- port) drops the prediction until the next lookup.
                    if acc_write = '1' and
                       (acc_addr(15 downto 8) = X"FF" or
                        acc_addr(15 downto 12) = X"D" or
                        is_cpu_port_address(acc_addr))
                    then
                        pred_valid <= '0';
                    end if;
                    if acc_write = '1' and c64_mode = '1' and
                       acc_addr(23 downto 16) = X"00"
                    then
                        dbg_map_any(to_integer(unsigned(port_map))) <= '1';
                        if acc_addr(15 downto 12) = X"D" then
                            dbg_map_d(to_integer(unsigned(port_map))) <= '1';
                            -- I/O banked out: CHAREN low, or both ROM lines
                            -- low. Either way $D000-$DFFF is RAM for writes.
                            if (port_map(2) = '0' or
                                (port_map(1) = '0' and port_map(0) = '0')) and
                               dbg_uio_cnt /= X"FFFF"
                            then
                                dbg_uio_cnt <= dbg_uio_cnt + 1;
                            end if;
                        end if;
                    end if;
                    if acc_write = '1' and c64_mode = '1' and
                       acc_addr(23 downto 16) = X"00" and
                       acc_addr(15 downto 0) = X"D011" and
                       is_io_address(acc_addr, mmu_cr, c64_mode, port_map)
                    then
                        c64_vic_d011 <= acc_d_out(6 downto 0);
                    end if;
                    if acc_read = '1' or acc_write = '1' then
                        pending_fetch <= '0';

                        -- Mapping-coherence boundary. The buffer is physically
                        -- tagged, so a mapping change needs no flush: the
                        -- next access simply translates to another physical
                        -- line. CPU-port and SuperCPU-register writes still
                        -- flush (rare, and they swap whole ROM images), but
                        -- MMU writes no longer do: BASIC 7 switches banks
                        -- through $FF00 several times per variable access,
                        -- and flushing there emptied the cache tens of times
                        -- per FOR/NEXT iteration (C128 mode ran 75 jiffies
                        -- where C64 mode ran 46 on the same core).
                        if acc_write = '1' and
                           (is_cpu_port_address(acc_addr) or
                            scpu_io_internal(acc_addr))
                        then
                            flush_fetch := true;
                        end if;

                        -- RAMLink control is snooped by the SuperCPU glue, but
                        -- the write must still continue to cartridge I/O.
                        if acc_write = '1' and
                           is_io_address(acc_addr, mmu_cr, c64_mode, port_map)
                        then
                            if acc_addr(15 downto 0) = X"DF7E" then
                                ramlink <= '1';
                            elsif acc_addr(15 downto 0) = X"DF7F" then
                                ramlink <= '0';
                            end if;
                        end if;

                        -- NOTE: a VDC recovery gate used to sit here, holding
                        -- off a second $D6xx access until the next PHI2 tick,
                        -- per the documented rule that the 8563 needs a 1 MHz
                        -- cycle to complete an operation. Removed: the firmware
                        -- probe hammers $D600/$D601 over DMA with no gate at
                        -- all and gets perfectly healthy status back ($A1/$81 --
                        -- ready set, VBLANK toggling), so the gate was not
                        -- buying anything and was the newest thing in the path
                        -- that stalls. vdc_recover is still computed and
                        -- reported in the debug byte for observation.
                        -- Gated: in C64 mode $FF00-$FF04 must fall through to the
                        -- DRAM path, where the C64 arm of
                        -- c128_system_rom_visible() returns plain KERNAL ROM --
                        -- which is what hardware measures there.
                        if is_mmu_config_address(acc_addr) and c64_mode = '0' then
                            pending_addr <= resize(unsigned(acc_addr), pending_addr'length);
                            pending_cpu_addr <= acc_addr;
                            pending_low <= unsigned(acc_addr(1 downto 0));
                            pending_read <= acc_read;
                            pending_vpa <= acc_vpa;
                            pending_opfetch <= acc_opfetch;

                            if acc_read = '1' then
                                case acc_addr(15 downto 0) is
                                when X"FF00" =>
                                    data_byte := c128_mmu_read_data(c128_mmu_regs, 0);
                                when X"FF01" =>
                                    data_byte := c128_mmu_read_data(c128_mmu_regs, 1);
                                when X"FF02" =>
                                    data_byte := c128_mmu_read_data(c128_mmu_regs, 2);
                                when X"FF03" =>
                                    data_byte := c128_mmu_read_data(c128_mmu_regs, 3);
                                when X"FF04" =>
                                    data_byte := c128_mmu_read_data(c128_mmu_regs, 4);
                                when others =>
                                    data_byte := X"00";
                                end case;
                                cpu_d_in <= data_byte;
                            else
                                data_byte := acc_d_out;
                                case acc_addr(15 downto 0) is
                                when X"FF00" =>
                                    mmu_cr <= acc_d_out;
                                    c128_mmu_regs(0) <= acc_d_out;
                                when X"FF01" =>
                                    mmu_cr <= c128_mmu_regs(1);
                                    c128_mmu_regs(0) <= c128_mmu_regs(1);
                                when X"FF02" =>
                                    mmu_cr <= c128_mmu_regs(2);
                                    c128_mmu_regs(0) <= c128_mmu_regs(2);
                                when X"FF03" =>
                                    mmu_cr <= c128_mmu_regs(3);
                                    c128_mmu_regs(0) <= c128_mmu_regs(3);
                                when X"FF04" =>
                                    mmu_cr <= c128_mmu_regs(4);
                                    c128_mmu_regs(0) <= c128_mmu_regs(4);
                                when others =>
                                    null;
                                end case;
                            end if;

                            if acc_read = '0' then
                                stall_cnt <= unsigned(mmu_stall);
                            end if;
                            mem_state <= state_ready;
                        elsif acc_read = '1' and
                              c64_mode = '0' and
                              acc_addr(23 downto 16) = X"00" and
                              acc_addr(15 downto 12) = X"D" and
                              charrom_map = '1'
                        then
                            -- C128 CPU-VISIBLE CHARACTER ROM. I/O banked OUT
                            -- with HIROM = 00 exposes it at $D000-$DFFF;
                            -- confirmed on the real 8502, $D000 reads
                            -- 3C 66 6E 6E 60 62 3C 00, the '@' glyph.
                            --
                            -- NO scpu_io_internal() TERM, deliberately: with
                            -- I/O banked out there is no I/O in this range at
                            -- all, so nothing may claim it - not $D07x/$D0Bx,
                            -- not $D2xx/$D3xx, not the colour-RAM decode.
                            -- Excluding them cost exactly the glyphs at those
                            -- addresses: N, O, V, W and the shifted set.
                            --
                            -- KEPT SEPARATE from the C64 branch below even
                            -- though the bodies match. Merging them into one
                            -- condition was tried and measured: seed 13 went
                            -- -0.488 to -0.988. Do not merge again.
                            next_addr := unsigned(g_c64_char_base(25 downto 0));
                            next_addr(11 downto 0) := unsigned(acc_addr(11 downto 0));

                            pending_addr <= next_addr;
                            pending_cpu_addr <= acc_addr;
                            pending_low <= next_addr(1 downto 0);
                            pending_read <= '1';
                            pending_vpa <= acc_vpa;
                            pending_opfetch <= acc_opfetch;
                            pending_mirror <= '0';
                            pending_dma_io <= '0';

                            pending_fetch <= '1';
                            fetch_cache_rd_index <= next_addr(10 downto 2);
                            fetch_cache_lookup_ready <= '0';
                            mem_state <= state_fetch_lookup;
                            fetch_bypass <= '1';
                        elsif acc_read = '1' and
                              c64_mode = '1' and
                              acc_addr(23 downto 16) = X"00" and
                              acc_addr(15 downto 12) = X"D" and
                              port_map(2) = '0' and
                              (port_map(1) or port_map(0)) = '1' and
                              not interrupt_icr_ack
                        then
                            -- C64 CPU-visible character generator ROM.
                            -- CHAREN low with either ROM line high maps the
                            -- complete 4K character ROM on reads, including
                            -- addresses that become SuperCPU registers while
                            -- I/O is visible. Writes still hit RAM underneath
                            -- and take the normal path below.
                            next_addr := unsigned(g_c64_char_base(25 downto 0));
                            -- +$1000: the embedded 901225-01 image. The page
                            -- base holds the C128 half captured from the live
                            -- machine; C64 mode must serve the C64 half, which
                            -- differs in 97 bytes (lowercase/shifted set).
                            next_addr(12) := '1';
                            next_addr(11 downto 0) := unsigned(acc_addr(11 downto 0));

                            pending_addr <= next_addr;
                            pending_cpu_addr <= acc_addr;
                            pending_low <= next_addr(1 downto 0);
                            pending_read <= '1';
                            pending_vpa <= acc_vpa;
                            pending_opfetch <= acc_opfetch;
                            pending_mirror <= '0';
                            pending_dma_io <= '0';

                            pending_fetch <= '1';
                            fetch_cache_rd_index <= next_addr(10 downto 2);
                            fetch_cache_lookup_ready <= '0';
                            mem_state <= state_fetch_lookup;
                            fetch_bypass <= '1';
                        elsif is_io_address(acc_addr, mmu_cr, c64_mode, port_map) and
                              not scpu_io_internal(acc_addr) and
                              acc_read = '1' and
                              acc_addr(15 downto 10) = "110110"
                        then
                            -- SUPERCPU V2 FULL-BYTE COLOUR-RAM CACHE.
                            --
                            -- Physical $D800-$DBFF stores only four bits. A
                            -- v2 SuperCPU captures each complete byte in its
                            -- bank-$01 SRAM and answers CPU reads from there;
                            -- the physical chip still receives writes so the
                            -- VIC sees the low nibble. Software depends on the
                            -- stable upper nibble for colour-table RMW loops.
                            --
                            -- Route reads through the existing registered DDR
                            -- path instead of adding another input to the wide
                            -- io_read_data mux. Bank $01 selects the writable
                            -- C64 or C128 shadow according to the current mode.
                            if c64_mode = '1' then
                                next_addr := unsigned(g_c64_rom_base(25 downto 0));
                            else
                                next_addr := unsigned(g_c128_rom_base(25 downto 0));
                            end if;
                            next_addr(15 downto 0) := unsigned(acc_addr(15 downto 0));

                            pending_addr <= next_addr;
                            pending_cpu_addr <= acc_addr;
                            pending_low <= next_addr(1 downto 0);
                            pending_read <= '1';
                            pending_vpa <= acc_vpa;
                            pending_opfetch <= acc_opfetch;
                            pending_mirror <= '0';
                            pending_dma_io <= '0';

                            pending_fetch <= '1';
                            fetch_cache_rd_index <= next_addr(10 downto 2);
                            fetch_cache_lookup_ready <= '0';
                            mem_state <= state_fetch_lookup;
                            fetch_bypass <= '1';
                        elsif (is_io_address(acc_addr, mmu_cr, c64_mode, port_map) or
                               interrupt_icr_ack) and
                              not scpu_io_internal(acc_addr) then
                            if mirror_pending_valid = '1' and
                               acc_addr(15 downto 0) /= X"DD00" and
                               not interrupt_icr_ack and
                               not (jiffy_critical = '1' and
                                    acc_addr(15 downto 0) = X"D030")
                            then
                                -- Preserve host-bus ordering: posted RAM
                                -- mirrors may drain behind ordinary shadow
                                -- RAM work, but not past a real chipset
                                -- access that software uses as a barrier.
                                -- $DD00 is exempt so the write that asserts
                                -- DATA after a received byte cannot deadlock
                                -- behind that byte's destination-store mirror.
                                mirror_barrier_wait := true;
                                null;
                            else
                            -- WATCH THE IEC LINES SPECIFICALLY, not all of
                            -- CIA2.
                            --
                            -- $DD00 bit assignments on a C64:
                            --   1-0  VIC BANK SELECT  (nothing to do with IEC)
                            --   2    RS-232 TXD
                            --   3    ATN  out
                            --   4    CLK  out
                            --   5    DATA out
                            --   6    CLK  in
                            --   7    DATA in
                            --
                            -- Triggering on any $DDxx access meant a game
                            -- switching VIC banks -- bits 1-0 of this very
                            -- register -- dropped the machine to 1 MHz and
                            -- deferred display updates for no reason, as did
                            -- the user port and the timers at $DD01 upwards.
                            --
                            -- A READ of $DD00 is how the serial routines sample
                            -- CLK and DATA in, so it always counts. A WRITE
                            -- counts only when it actually MOVES an IEC output
                            -- (bits 5-3); a write that leaves them alone is a
                            -- bank switch or an RS-232 poke and is ignored.
                            -- Record the access only. Deciding whether it
                            -- moved an IEC line happens in p_iec_watch below:
                            -- doing the comparison here put it in the state
                            -- machine's critical path and cost 1.2 ns, failing
                            -- timing outright.
                            if acc_addr(15 downto 0) = X"DD00" then
                                dd00_hit  <= '1';
                                dd00_read <= acc_read;
                                dd00_data <= acc_d_out;
                            end if;
                            -- CIA1 FAST-SERIAL, the block/burst data path.
                            --
                            -- LOAD freezes hard and RUN/STOP+RESTORE cannot
                            -- recover it, while byte-at-a-time GET# reads all
                            -- 736 bytes exactly like the real card. The
                            -- difference is the path: ACPTR is pure $DD00, but
                            -- the C128 block transfer moves data through CIA1's
                            -- shift register and never touches $DD00 at all.
                            --
                            -- So iec_active stayed LOW through a LOAD, firmware
                            -- did not defer the VDC hand-off -- the one thing
                            -- gated on it -- and the hand-off STOPS THE HOST for
                            -- tens of milliseconds, hard clock-gating the shadow
                            -- mid-transfer. With no timeout in the master
                            -- (:3056 "the master has no abort") and no edge
                            -- detector on cpu_rdy_in, a lost ready window is a
                            -- permanent deadlock, which is exactly a freeze that
                            -- RUN/STOP cannot clear.
                            --
                            -- Severity tracks $DD00 content: GET# is all $DD00
                            -- and is perfect; DIRECTORY has some and manages a
                            -- line or two; LOAD has almost none and freezes.
                            --
                            -- Real C128 chipset (VIC, SID, CIA1/2, VDC, colour
                            -- RAM): issue a cycle on the expansion bus.
                            pending_addr <= resize(unsigned(acc_addr), pending_addr'length);
                            pending_cpu_addr <= acc_addr;
                            pending_read <= acc_read;
                            pending_wdata <= acc_d_out;
                            pending_vpa <= acc_vpa;
                            pending_opfetch <= acc_opfetch;

                            -- A CIA ICR read is also its interrupt acknowledge.
                            -- interrupt_icr_ack only reaches here when $DC0D/$DD0D
                            -- is genuinely I/O-mapped (CHAREN & (HIRAM|LORAM)); it
                            -- does NOT override CHAREN/RAM mapping - a banked-out
                            -- or CHAREN-masked read stays RAM/char-ROM above. On a
                            -- real mapped ICR read it uses this existing I/O path
                            -- (no extra pending-address mux) and bypasses posted
                            -- mirrors: the interrupt entry's stack writes are
                            -- already complete, and delaying this acknowledge
                            -- would leave /IRQ or /NMI asserted.
                            if interrupt_icr_ack then
                                pending_mirror <= '0';
                                if acc_addr(15 downto 0) = X"DC0D" then
                                    cia1_icr_flags <= (others => '0');
                                end if;
                                if dbg_icr_recover /= X"FF" then
                                    dbg_icr_recover <= dbg_icr_recover + 1;
                                end if;
                            end if;

                            if acc_read = '0' and
                               acc_addr(15 downto 10) = "110110"
                            then
                                -- Cache the complete byte in bank $01 first;
                                -- state_write_complete then reuses the normal
                                -- write-through path for the physical colour
                                -- RAM cycle, with typed I/O intent preserved.
                                if c64_mode = '1' then
                                    next_addr := unsigned(g_c64_rom_base(25 downto 0));
                                else
                                    next_addr := unsigned(g_c128_rom_base(25 downto 0));
                                end if;
                                next_addr(15 downto 0) := unsigned(acc_addr(15 downto 0));

                                pending_addr <= next_addr;
                                pending_low <= next_addr(1 downto 0);
                                pending_mirror <= '1';
                                pending_dma_io <= '1';
                                fetch_upd_pending <= '1';

                                mem_req_i.request <= '1';
                                mem_req_i.address <= next_addr;
                                mem_req_i.address(1 downto 0) <= "00";
                                mem_req_i.read_writen <= '0';
                                mem_req_i.byte_en <= byte_enable(next_addr(1 downto 0));
                                mem_req_i.data <= write_data(acc_d_out, next_addr(1 downto 0));
                                mem_state <= state_req;
                            else
                                io_req_valid          <= '1';
                                io_req_rw             <= acc_read;
                                io_req_io             <= '1';
                                io_req_addr           <= unsigned(acc_addr(15 downto 0));
                                io_req_data           <= acc_d_out;

                                -- RELOCATE THE GRAPHICS VIDEO MATRIX, at
                                -- the point the write is captured, with
                                -- cpu_addr and cpu_d_out still live. See the
                                -- other $D018 site for why this is
                                -- permanent.
                                if c_matrix_relocation and
                                   c64_mode = '0' and acc_read = '0' and
                                   acc_addr(15 downto 0) = X"D018" and
                                   acc_d_out(7 downto 4) = "0111"
                                then
                                    io_req_data <= "0011" & acc_d_out(3 downto 0);
                                end if;

                                if acc_read = '0' and
                                   acc_addr(15 downto 0) = X"D011"
                                then
                                    vic_bmm <= acc_d_out(5);
                                end if;
                                pending_dma_io        <= '1';
                                if acc_read = '0' and c64_mode = '1' and
                                   acc_addr(23 downto 16) = X"00" and
                                   acc_addr(15 downto 12) = X"D"
                                then
                                    dbg_d_io <= dbg_d_io + 1;
                                end if;
                                mem_state <= state_dma_req;
                            end if;

                            if c_matrix_relocation and
                               c64_mode = '0' and
                               acc_addr(15 downto 0) = X"D018" and
                               acc_read = '0' and
                               acc_d_out(7 downto 4) = "0111"
                            then
                                dma_req_i.data <= "0011" & acc_d_out(3 downto 0);
                            end if;

                            if acc_addr(15 downto 0) = X"D011" and
                               acc_read = '0'
                            then
                                vic_bmm <= acc_d_out(5);
                            end if;
                            end if;
                        elsif is_io_address(acc_addr, mmu_cr, c64_mode, port_map) then
                            pending_addr <= resize(unsigned(acc_addr), pending_addr'length);
                            pending_cpu_addr <= acc_addr;
                            pending_low <= unsigned(acc_addr(1 downto 0));
                            pending_read <= acc_read;
                            pending_vpa <= acc_vpa;
                            pending_opfetch <= acc_opfetch;

                            if acc_read = '1' then
                                -- Gated: reads then fall through to io_read_data()'s
                                -- "when others => X\"00\"", which is exactly what
                                -- hardware returns for $D500-$D50B in C64 mode.
                                -- It also gates off the col80 substitution
                                -- below, which is meaningless there.
                                if is_c128_mmu_address(acc_addr) and c64_mode = '0' then
                                    data_byte := c128_mmu_read_data(c128_mmu_regs,
                                                                    to_integer(unsigned(acc_addr(3 downto 0))));

                                    -- $D505 bit 7 is the 40/80 COLUMN KEY, a
                                    -- hardware input rather than something
                                    -- software writes. The model could only
                                    -- ever return what was written to it, so
                                    -- the shadow CPU never saw the key change
                                    -- and stayed in 40-column mode -- which is
                                    -- why it never wrote the VDC. Substitute
                                    -- the real state, sampled by firmware from
                                    -- the physical MMU.
                                    if acc_addr(15 downto 0) = X"D505" then
                                        data_byte(7) := col80;
                                    end if;

                                    cpu_d_in <= data_byte;
                                    mem_state <= state_ready;
                                elsif acc_addr(15 downto 0) = X"D600" then
                                    -- VDC status: bit 7 set means ready for $D601 access.
                                    data_byte := X"80";
                                    cpu_d_in <= data_byte;
                                    mem_state <= state_ready;
                                elsif acc_addr(15 downto 0) = X"D601" then
                                    vdc_data_read := false;
                                    case to_integer(vdc_selected_register) is
                                    when 18 =>
                                        data_byte := std_logic_vector(vdc_update_address(15 downto 8));
                                        vdc_registers(18) <= std_logic_vector(vdc_update_address(15 downto 8));
                                    when 19 =>
                                        data_byte := std_logic_vector(vdc_update_address(7 downto 0));
                                        vdc_registers(19) <= std_logic_vector(vdc_update_address(7 downto 0));
                                    when 31 =>
                                        -- READ VDC DISPLAY RAM FROM MEMORY.
                                        --
                                        -- This is the whole ballgame in
                                        -- 80-column mode. C128 screen memory
                                        -- lives inside the VDC, not in system
                                        -- RAM, so the editor READS IT BACK
                                        -- constantly: to tokenise the line you
                                        -- typed when you press RETURN, to
                                        -- scroll, to insert and delete, and for
                                        -- the cursor's read-modify-write of the
                                        -- attribute byte.
                                        --
                                        -- Returning vdc_registers(31) -- the
                                        -- last byte WRITTEN -- meant every one
                                        -- of those reads got a wrong answer.
                                        -- BASIC read garbage instead of your
                                        -- line and answered SYNTAX ERROR on
                                        -- input as simple as PRINT 4; the
                                        -- editor read garbage and wrote it
                                        -- straight back, which is the random
                                        -- characters and creeping corruption.
                                        -- 40-column mode was unaffected because
                                        -- the VIC screen is in system RAM and
                                        -- never comes through here.
                                        --
                                        -- It was disabled on the belief that it
                                        -- was "the ONLY FPGA change between a
                                        -- confirmed-good display and blocky
                                        -- garbage". That attribution was wrong:
                                        -- the garbage was a FIRMWARE defect,
                                        -- found later -- the blit generator
                                        -- patched the wrong STA, so the host
                                        -- routine copied from $0300 (the VIC
                                        -- screen and KERNAL vectors) instead of
                                        -- $1300. This read was reverted for a
                                        -- fault it did not cause.
                                        --
                                        -- The address is the PRE-increment one,
                                        -- matching how the write path captures:
                                        -- vdc_read_addr takes vdc_update_address
                                        -- as a signal assignment, so it lands
                                        -- next cycle -- which is exactly when
                                        -- state_vdc_read consumes it, while
                                        -- vdc_update_address has moved on.
                                        vdc_read_addr <= vdc_update_address;
                                        vdc_data_read := true;
                                        vdc_next_address := vdc_update_address +
                                                            to_unsigned(1, vdc_next_address'length);
                                        vdc_update_address <= vdc_next_address;
                                        vdc_registers(18) <= std_logic_vector(vdc_next_address(15 downto 8));
                                        vdc_registers(19) <= std_logic_vector(vdc_next_address(7 downto 0));
                                    when others =>
                                        if vdc_selected_register <= to_unsigned(36, vdc_selected_register'length) then
                                            data_byte := vdc_registers(to_integer(vdc_selected_register));
                                        else
                                            data_byte := X"FF";
                                        end if;
                                    end case;

                                    if vdc_data_read then
                                        mem_state <= state_vdc_read;
                                    else
                                        cpu_d_in <= data_byte;
                                        mem_state <= state_ready;
                                    end if;
                                elsif acc_addr(15 downto 8) = X"D2" or
                                   acc_addr(15 downto 8) = X"D3"
                                then
                                    if acc_addr(23 downto 16) = X"01" then
                                        -- Ungated physical SRAM. Bank-$00's
                                        -- allocation registers and animation
                                        -- read quirk do not exist here.
                                        private_addr <= unsigned(acc_addr(8 downto 0));
                                        private_en <= '1';
                                        mem_state <= state_private_wait;
                                    else
                                        case acc_addr(15 downto 0) is
                                        when X"D27C" =>
                                            data_byte := alloc_first_page;
                                            cpu_d_in <= data_byte;
                                            mem_state <= state_ready;
                                        when X"D27D" =>
                                            data_byte := alloc_first_bank;
                                            cpu_d_in <= data_byte;
                                            mem_state <= state_ready;
                                        when X"D27E" =>
                                            data_byte := alloc_last_page;
                                            cpu_d_in <= data_byte;
                                            mem_state <= state_ready;
                                        when X"D27F" =>
                                            data_byte := alloc_last_bank;
                                            cpu_d_in <= data_byte;
                                            mem_state <= state_ready;
                                        when others =>
                                            private_addr <= unsigned(acc_addr(8 downto 0));
                                            private_en <= '1';
                                            data_byte := X"00";
                                            mem_state <= state_private_wait;
                                        end case;
                                    end if;
                                else
                                    -- NOTE: $D019 does NOT reach this branch.
                                    -- scpu_io_internal() claims only $D07x,
                                    -- $D0Bx, $D2xx, $D3xx and $D5xx, so
                                    -- $D019 is taken by the external-I/O
                                    -- branch above and already goes to the
                                    -- physical VIC, reads and writes both.
                                    -- The io_read_data() case for it is dead
                                    -- code. Adding $D019 here was a no-op.
                                    data_byte := io_read_data(acc_addr,
                                                              raster_counter,
                                                              vic_irq_flags,
                                                              vic_irq_mask,
                                                              cia1_icr_flags,
                                                              cia1_icr_mask,
                                                              cia1_cra,
                                                              hwregs_enabled,
                                                              sys_1mhz,
                                                              soft_1mhz,
                                                              dos_ext,
                                                              ramlink,
                                                              optim_reg,
                                                              c64_mode);

                                    -- SUPERCPU FRONT-PANEL SWITCHES.
                                    -- b7 JiffyDOS, b6 speed (1 = Normal).
                                    --
                                    -- Patched here rather than inside
                                    -- io_read_data() for the same reason
                                    -- $D505's col80 bit is patched outside it:
                                    -- that function is a wide combinational
                                    -- mux driving cpu_d_in, and feeding two
                                    -- more signals into it blew timing across
                                    -- the whole design (TNS -28.762 at 98%).
                                    --
                                    -- It was first placed beside the col80
                                    -- patch, which sits inside
                                    -- "is_c128_mmu_address(cpu_addr) and
                                    -- c64_mode = '0'" -- so it required $D0B5
                                    -- to also be a C128 MMU address and could
                                    -- never fire. PEEK(53429) AND 128 returned
                                    -- 0 as a result. THIS is the branch that
                                    -- actually serves $D0Bx.
                                    if acc_addr(15 downto 4) = X"D0B" then
                                        if acc_addr(3 downto 0) = X"5" or
                                           acc_addr(3 downto 0) = X"6"
                                        then
                                            data_byte(7) := jiffy;
                                            data_byte(6) := not turbo;
                                        elsif acc_addr(3 downto 0) = X"8" or
                                              acc_addr(3 downto 0) = X"9"
                                        then
                                            data_byte(6) := data_byte(6) or (not turbo);
                                        end if;
                                    end if;

                                    cpu_d_in <= data_byte;
                                    if acc_addr(15 downto 0) = X"DC0D" then
                                        cia1_icr_flags <= (others => '0');
                                    end if;
                                    mem_state <= state_ready;
                                end if;
                            else
                                data_byte := acc_d_out;

                                if is_c128_mmu_address(acc_addr) and c64_mode = '0' then
                                    stall_cnt <= unsigned(mmu_stall);
                                end if;

                                case acc_addr(15 downto 0) is
                                when X"D500" =>
                                    -- Gated: in C64 mode $D5xx is the SID
                                    -- mirror, and a game poking here would
                                    -- otherwise reprogram the RAM decoder.
                                    if c64_mode = '0' then
                                        c128_mmu_regs(0) <= acc_d_out;
                                        mmu_cr <= acc_d_out;
                                    end if;
                                when X"D501" =>
                                    c128_mmu_regs(1) <= acc_d_out;
                                when X"D502" =>
                                    c128_mmu_regs(2) <= acc_d_out;
                                when X"D503" =>
                                    c128_mmu_regs(3) <= acc_d_out;
                                when X"D504" =>
                                    c128_mmu_regs(4) <= acc_d_out;
                                when X"D505" =>
                                    if c64_mode = '0' then
                                        if acc_d_out(6) = '1' then
                                            -- C64 MODE ENGAGES HERE.
                                            c64_mode <= '1';

                                            -- PUT THE CPU PORT IN ITS C64
                                            -- POWER-ON STATE.
                                            --
                                            -- This block reset c64_mode, the
                                            -- hardware-register gate and the
                                            -- MMU model, but left the 6510
                                            -- port at whatever the C128 had.
                                            -- Bits 2-0 are LORAM, HIRAM and
                                            -- CHAREN, and CHAREN decides
                                            -- whether $D000-$DFFF is I/O or
                                            -- CHARACTER ROM. With it clear,
                                            -- the C64's IOINIT writes to
                                            -- $DC00/$DD00 land in RAM instead
                                            -- of the chips, so CIA2's DDR is
                                            -- never configured for the IEC
                                            -- lines and the first disk
                                            -- transfer after GO64 deadlocks.
                                            --
                                            -- Measured: the first LOAD after
                                            -- GO64 always froze, and after a
                                            -- RUN/STOP+RESTORE -- which runs
                                            -- the NMI handler, and with it
                                            -- IOINIT and CLRCHN, under sane
                                            -- banking -- every later attempt
                                            -- worked.
                                            --
                                            -- $2F/$37 is what a C64 holds
                                            -- after reset: all three lines
                                            -- outputs and all three high, so
                                            -- I/O and both ROMs are visible.
                                            cpu_port_ddr  <= X"2F";
                                            cpu_port_data <= X"37";
                                            port_map      <= "111";

                                            -- Close the hardware-register gate.
                                            -- It makes $FE00's
                                            -- "BIT $D0B2 / BMI $FE0A" fall
                                            -- through to JMP $FC90 -- the
                                            -- SuperCPU cold start, which
                                            -- rebuilds the bank-$01 shadow from
                                            -- ROM bank $F8 the way real
                                            -- hardware does. That matters: the
                                            -- C64 installer's block moves are
                                            -- NOT all identity (it swaps $6000
                                            -- and $8000), so a straight preload
                                            -- would put KERNAL layer 2 in the
                                            -- wrong place.
                                            hwregs_enabled <= '0';

                                            -- Park the MMU model at its identity
                                            -- configuration. c_c128_mmu_reset IS
                                            -- the flat map -- CR $00, RCR $04
                                            -- (bottom 1K common), P0 $00, P1
                                            -- $01 -- and with those values every
                                            -- arm of c128_logical_ram_address()
                                            -- degenerates to a pass-through.
                                            -- That is why C64 mode needs no
                                            -- second RAM decoder at all. The
                                            -- constant is already driven onto
                                            -- these registers by the reset
                                            -- block, so the load mux gains one
                                            -- enable term and nothing else.
                                            c128_mmu_regs <= c_c128_mmu_reset;
                                            mmu_cr <= X"00";
                                            -- The reference initialises the
                                            -- optimisation register per mode:
                                            -- $C1 in C128, $C7 in C64
                                            -- (registers.cpp line 59). Both
                                            -- decode to the DEFAULT mirror
                                            -- region, but $D0B0/B2/B8/BC
                                            -- reads expose optim(2..0), so a
                                            -- native program in C64 mode must
                                            -- see %111 there, not %001.
                                            optim_reg <= X"C7";
                                        else
                                            c128_mmu_regs(5) <= (c128_mmu_regs(5) and X"80") or
                                                                (acc_d_out and X"7F");
                                        end if;
                                    end if;
                                when X"D506" =>
                                    if c64_mode = '0' then
                                        c128_mmu_regs(6) <= acc_d_out;
                                    end if;
                                when X"D507" =>
                                    if c64_mode = '0' then
                                        c128_mmu_regs(7) <= acc_d_out;
                                    end if;
                                when X"D508" =>
                                    if c64_mode = '0' then
                                        c128_mmu_regs(8) <= acc_d_out;
                                    end if;
                                when X"D509" =>
                                    if c64_mode = '0' then
                                        c128_mmu_regs(9) <= acc_d_out;
                                    end if;
                                when X"D50A" =>
                                    if c64_mode = '0' then
                                        c128_mmu_regs(10) <= acc_d_out;
                                    end if;
                                when X"D50B" =>
                                    c128_mmu_regs(11) <= acc_d_out;
                                when X"D600" =>
                                    vdc_selected_register <= unsigned(acc_d_out(5 downto 0));
                                when X"D601" =>
                                    case to_integer(vdc_selected_register) is
                                    when 18 =>
                                        vdc_registers(18) <= acc_d_out;
                                        vdc_update_address(15 downto 8) <= unsigned(acc_d_out);
                                    when 19 =>
                                        vdc_registers(19) <= acc_d_out;
                                        vdc_update_address(7 downto 0) <= unsigned(acc_d_out);
                                    when 30 =>
                                        -- BLOCK FILL or BLOCK COPY.
                                        --
                                        -- Writing the count triggers the
                                        -- operation. R24 bit 7 selects: clear
                                        -- for fill from R31, set for copy from
                                        -- R32/R33. A count of zero means 256.
                                        --
                                        -- This used to advance the update
                                        -- address and write nothing, so the
                                        -- KERNAL's screen clear never reached
                                        -- the capture buffer and untouched
                                        -- cells kept their uninitialised
                                        -- contents. Scrolling, which uses copy,
                                        -- was equally invisible.
                                        vdc_registers(30) <= acc_d_out;

                                        if acc_d_out = X"00" then
                                            vdc_burst_count <= to_unsigned(256, vdc_burst_count'length);
                                        else
                                            vdc_burst_count <= resize(unsigned(acc_d_out), vdc_burst_count'length);
                                        end if;

                                        vdc_burst_addr <= vdc_update_address;
                                        vdc_burst_data <= vdc_registers(31);
                                        vdc_burst_src  <= unsigned(vdc_registers(32)) &
                                                          unsigned(vdc_registers(33));
                                        vdc_burst_copy <= vdc_registers(24)(7);

                                        vdcq_data_i <= vdc_registers(24)(7) & (not vdc_registers(24)(7)) &
                                                       "000000" & std_logic_vector(vdc_update_address) & acc_d_out;
                                        vdcq_we_i <= '1';
                                        vdcq_pend_valid <= '1';
                                        if vdc_registers(24)(7) = '1' then
                                            vdcq_pend_data <= "11000000" & vdc_registers(32) & vdc_registers(33) & X"00";
                                        else
                                            vdcq_pend_data <= "11000000" & X"0000" & vdc_registers(31);
                                        end if;
                                    when 31 =>
                                        vdc_registers(31) <= acc_d_out;
                                        vdcq_data_i <= "00000000" & std_logic_vector(vdc_update_address) & acc_d_out;
                                        vdcq_we_i <= '1';
                                        vdc_next_address := vdc_update_address +
                                                            to_unsigned(1, vdc_next_address'length);
                                        vdc_update_address <= vdc_next_address;
                                        vdc_registers(18) <= std_logic_vector(vdc_next_address(15 downto 8));
                                        vdc_registers(19) <= std_logic_vector(vdc_next_address(7 downto 0));
                                    when others =>
                                        if vdc_selected_register <= to_unsigned(36, vdc_selected_register'length) then
                                            vdc_registers(to_integer(vdc_selected_register)) <= acc_d_out;
                                        end if;
                                    end case;
                                when X"D019" =>
                                    vic_irq_flags <= vic_irq_flags and not acc_d_out(3 downto 0);
                                when X"D01A" =>
                                    vic_irq_mask <= acc_d_out(3 downto 0);
                                when X"DC0D" =>
                                    if acc_d_out(7) = '1' then
                                        cia1_icr_mask <= cia1_icr_mask or acc_d_out(4 downto 0);
                                    else
                                        cia1_icr_mask <= cia1_icr_mask and not acc_d_out(4 downto 0);
                                    end if;
                                when X"DC0E" =>
                                    cia1_cra <= acc_d_out;
                                    if (acc_d_out and X"41") = X"41" then
                                        cia1_serial_div <= (others => '0');
                                        cia1_serial_pending <= '1';
                                    end if;
                                when X"D072" =>
                                    sys_1mhz <= '1';
                                when X"D073" =>
                                    sys_1mhz <= '0';
                                when X"D074" =>
                                    if hwregs_enabled = '1' then
                                        optim_reg <= X"00";
                                    end if;
                                when X"D075" =>
                                    if hwregs_enabled = '1' then
                                        optim_reg <= X"40";
                                    end if;
                                when X"D076" =>
                                    if hwregs_enabled = '1' then
                                        optim_reg <= X"80";
                                    end if;
                                when X"D077" =>
                                    if hwregs_enabled = '1' then
                                        optim_reg <= X"C0";
                                    end if;
                                when X"D078" =>
                                    -- SIMM geometry/configuration on original
                                    -- hardware. This implementation has a fixed
                                    -- 16 MB SuperRAM aperture, so the accepted
                                    -- value cannot resize or alias the memory.
                                    null;
                                when X"D07A" =>
                                    soft_1mhz <= '1';
                                when X"D079" | X"D07B" =>
                                    soft_1mhz <= '0';
                                when X"D07E" =>
                                    hwregs_enabled <= '1';
                                when X"D07D" | X"D07F" =>
                                    hwregs_enabled <= '0';
                                when X"D0B2" =>
                                    if hwregs_enabled = '1' then
                                        sys_1mhz <= acc_d_out(6);
                                        if acc_d_out(7) = '0' then
                                            hwregs_enabled <= '0';
                                        end if;
                                    end if;
                                when X"D0B3" =>
                                    if hwregs_enabled = '1' then
                                        optim_reg <= (optim_reg and X"38") or
                                                     (acc_d_out and X"C7");
                                    end if;
                                when X"D0B4" =>
                                    if hwregs_enabled = '1' then
                                        optim_reg <= (optim_reg and X"3F") or
                                                     (acc_d_out and X"C0");
                                    end if;
                                when X"D0B6" =>
                                    if hwregs_enabled = '1' then
                                        bootmap_enabled <= '0';
                                    end if;
                                when X"D0B7" =>
                                    if hwregs_enabled = '1' then
                                        bootmap_enabled <= '1';
                                    end if;
                                when X"D0B8" =>
                                    if hwregs_enabled = '1' then
                                        soft_1mhz <= acc_d_out(7);
                                    end if;
                                when X"D0BC" =>
                                    if hwregs_enabled = '1' then
                                        dos_ext <= acc_d_out(7);
                                    end if;
                                when X"D0BE" =>
                                    if hwregs_enabled = '1' then
                                        dos_ext <= '1';
                                    end if;
                                when X"D0BD" | X"D0BF" =>
                                    dos_ext <= '0';
                                when others =>
                                    null;
                                end case;

                                if acc_addr(15 downto 8) = X"D2" or
                                   acc_addr(15 downto 8) = X"D3"
                                then
                                    private_wdata <= acc_d_out;
                                    if acc_addr(23 downto 16) = X"01" then
                                        -- The physical bank-$01 path is never
                                        -- write-protected by the register gate.
                                        private_addr <= unsigned(acc_addr(8 downto 0));
                                        private_en <= '1';
                                        private_we <= '1';
                                    else
                                        case acc_addr(15 downto 0) is
                                        when X"D27C" =>
                                            if hwregs_enabled = '1' then
                                                alloc_first_page <= acc_d_out;
                                            end if;
                                        when X"D27D" =>
                                            if hwregs_enabled = '1' then
                                                alloc_first_bank <= acc_d_out;
                                            end if;
                                        when X"D27E" =>
                                            alloc_last_page <= acc_d_out;
                                        when X"D27F" =>
                                            if hwregs_enabled = '1' then
                                                alloc_last_bank <= acc_d_out;
                                            end if;
                                        when others =>
                                            if hwregs_enabled = '1' then
                                                private_addr <= unsigned(acc_addr(8 downto 0));
                                                private_en <= '1';
                                                private_we <= '1';
                                            end if;
                                        end case;
                                    end if;
                                    mem_state <= state_private_wait;
                                elsif acc_addr(15 downto 0) = X"D601" and
                                      vdc_selected_register =
                                          to_unsigned(30, vdc_selected_register'length)
                                then
                                    -- Block operation: the R30 handler above
                                    -- has loaded the burst registers. Run it.
                                    if vdc_registers(24)(7) = '1' then
                                        mem_state <= state_vdc_copy_rd;
                                    else
                                        mem_state <= state_vdc_burst;
                                    end if;
                                elsif acc_addr(15 downto 0) = X"D601" and
                                      vdc_selected_register =
                                          to_unsigned(31, vdc_selected_register'length)
                                then
                                    -- VDC DISPLAY RAM CAPTURE.
                                    --
                                    -- Register 31 is the VDC's data port: a
                                    -- write stores a byte at the update address
                                    -- and auto-increments. Until now the model
                                    -- kept the registers and the address but
                                    -- DISCARDED the data, so the shadow CPU's
                                    -- 80-column screen content existed nowhere.
                                    --
                                    -- It has to exist somewhere, because the
                                    -- shadow CPU cannot write the real VDC at
                                    -- all: that chip's select is gated by 2MHZ
                                    -- from the VIC-IIe, which knows a DMA cycle
                                    -- when it sees one. The host 8502 CAN write
                                    -- it -- proven on hardware -- so the plan is
                                    -- to keep the content here and have the host
                                    -- replay it to the real chip.
                                    --
                                    -- Bank $F6 of the SuperRAM window is
                                    -- reserved and unused: user SuperRAM ends
                                    -- at $F5FFFF, since c_alloc_last_bank is
                                    -- $F6 with c_alloc_last_page $00, an
                                    -- exclusive bound. That gives a clean 64K,
                                    -- which covers BOTH VDC configurations --
                                    -- the stock 16K and the 64K found in the
                                    -- 128DCR and upgraded machines. The update
                                    -- address is 16 bits, so the full 64K is
                                    -- addressable with no paging. The firmware
                                    -- reads it back the same way it reads the
                                    -- screen shadow.
                                    --
                                    -- vdc_update_address is still the
                                    -- PRE-increment value here; the increment
                                    -- above is a signal assignment that lands
                                    -- next cycle. So this targets the right
                                    -- byte.
                                    --
                                    -- pending_mirror stays clear: this is VDC
                                    -- private memory and must never be pushed
                                    -- to the host's RAM.
                                    next_addr := unsigned(g_vdc_base(25 downto 0));
                                    next_addr(15 downto 0)  := vdc_update_address;

                                    dirty_mark_addr <= vdc_update_address(15 downto 8);
                                    dirty_mark_we <= '1';

                                    pending_addr <= next_addr;
                                    pending_cpu_addr <= acc_addr;
                                    pending_low <= next_addr(1 downto 0);
                                    pending_read <= '0';
                                    pending_wdata <= acc_d_out;
                                    pending_vpa <= acc_vpa;
                                    pending_opfetch <= acc_opfetch;
                                    pending_mirror <= '0';

                                    mem_req_i.request <= '1';
                                    mem_req_i.address <= next_addr;
                                    mem_req_i.address(1 downto 0) <= "00";
                                    mem_req_i.read_writen <= '0';
                                    mem_req_i.byte_en <= byte_enable(next_addr(1 downto 0));
                                    mem_req_i.data <= write_data(acc_d_out, next_addr(1 downto 0));
                                    mem_state <= state_req;
                                elsif acc_addr(15 downto 0) = X"D601" then
                                    -- Ordinary VDC register writes were already
                                    -- committed to vdc_registers above. Do not
                                    -- mirror them into VDC RAM: the old $1000+
                                    -- register window overlapped real display
                                    -- memory and corrupted bitmap workloads.
                                    mem_state <= state_ready;
                                elsif (acc_addr(15 downto 0) = X"D505" and
                                       c64_mode = '0' and acc_d_out(6) = '0') or
                                      (reg_echo = '1' and
                                       (acc_addr(15 downto 4) = X"D07" or
                                        acc_addr(15 downto 4) = X"D0B"))
                                then
                                    pending_addr <= resize(unsigned(acc_addr), pending_addr'length);
                                    pending_cpu_addr <= acc_addr;
                                    pending_read <= '0';
                                    pending_wdata <= acc_d_out;
                                    pending_mirror <= '0';

                                    io_req_valid          <= '1';
                                    io_req_rw             <= '0';
                                    io_req_io             <= '0';
                                    io_req_addr           <= unsigned(acc_addr(15 downto 0));
                                    io_req_data           <= acc_d_out;
                                    pending_dma_io        <= '0';

                                    dbg_echo_count <= dbg_echo_count + 1;
                                    mem_state <= state_dma_req;
                                else
                                    mem_state <= state_ready;
                                end if;
                            end if;

                        else
                            -- CPU-PORT READBACK.
                            --
                            -- Replaces the disabled $0058 operand override that
                            -- used to sit here with its enable tied low, so the
                            -- DRAM path pays nothing it was not already paying.
                            --
                            -- NOT gated on c64_mode, which changes C128-mode
                            -- behaviour too: $0000/$0001 reads used to come from
                            -- the mirrored DRAM copy. On a C128 the port's bit 6
                            -- is CAPS LOCK sense and bits 3/5 are cassette lines
                            -- -- real hardware inputs a latch cannot know -- and
                            -- the model returns the measured $43-class value
                            -- instead. If the C128 path regresses, gate this on
                            -- c64_mode for one LE and take the DRAM copy back.
                            if acc_read = '1' and is_cpu_port_address(acc_addr) then
                                data_byte := cpu_port_read(cpu_port_ddr,
                                                           cpu_port_data,
                                                           not acc_addr(0));
                                cpu_d_in <= data_byte;

                                mem_state <= state_ready;
                            else
                            -- This branch is inside mem_read-or-mem_write, so
                            -- mem_access is necessarily high and mem_read is
                            -- exactly cpu_we. Use the CPU's registered R/W
                            -- output directly; feeding mem_read here pulls the
                            -- VPA/VDA validity cone into physical translation.
                            next_addr := scpu_memory_address(acc_addr,
                                                             acc_we,
                                                             bootmap_enabled,
                                                             hwregs_enabled,
                                                             cpu_rom_vectors,
                                                             acc_vpb,
                                                             c128_mmu_regs,
                                                             c64_mode,
                                                             port_map);
                            -- 8502 CPU-PORT LATCH. Captured in both modes:
                            -- GO64 writes $E3 then $2F at $E24D/$E251 while
                            -- c64_mode is still '0', and the JMP ($FFFC) four
                            -- instructions later needs HIRAM = 1 to see the
                            -- KERNAL.
                            --
                            -- The existing write mirror still updates the host
                            -- DRAM cell, which is what the VIC and the firmware
                            -- read. It does NOT reach the real 8502's port latch
                            -- -- that chip is off the bus under /DMA -- and
                            -- never could.
                            if acc_read = '0' and is_cpu_port_address(acc_addr) then
                                if acc_addr(0) = '0' then
                                    cpu_port_ddr <= acc_d_out;
                                    port_map <= cpu_port_data(2 downto 0) or
                                                not acc_d_out(2 downto 0);
                                else
                                    cpu_port_data <= acc_d_out;
                                    port_map <= acc_d_out(2 downto 0) or
                                                not cpu_port_ddr(2 downto 0);
                                end if;
                            end if;

                            pending_addr <= next_addr;
                            pending_cpu_addr <= acc_addr;
                            pending_low <= next_addr(1 downto 0);
                            pending_read <= acc_read;
                            pending_wdata <= acc_d_out;

                            if acc_opfetch = '1' and
                               acc_addr(15 downto 0) = X"FF48"
                            then
                                dbg_ff48_source <= "000";
                                dbg_ff48_source_data <= X"00";
                                dbg_ff48_phys <= next_addr;
                            end if;

                            -- Count every bank-$00 write into the video
                            -- matrix, whether or not it ends up mirrored.
                            if acc_read = '0' and
                               acc_addr(23 downto 16) = X"00" and
                               acc_addr(15 downto 10) = "000111"
                            then
                                dbg_wr_1c <= dbg_wr_1c + 1;
                            end if;

                            if acc_read = '0' and mirror_off = '0' and
                               ((is_cpu_port_address(acc_addr) and c64_mode = '0') or
                                (mirror_window(acc_addr, optim_reg, c64_mode) and
                                 c128_logical_ram_address(acc_addr,
                                    c128_mmu_regs)(23 downto 16) = X"00"))
                            then
                                pending_mirror <= '1';
                            else
                                pending_mirror <= '0';
                            end if;
                            pending_dma_io <= '0';
                            if acc_read = '0' and c64_mode = '1' and
                               acc_addr(23 downto 16) = X"00" and
                               acc_addr(15 downto 12) = X"D"
                            then
                                dbg_d_ram <= dbg_d_ram + 1;
                            end if;
                            pending_vpa <= acc_vpa;
                            pending_opfetch <= acc_opfetch;
                            pending_fetch <= acc_read and (acc_vpa or acc_vda);
                            if acc_read = '1' then
                                if pred_valid = '1' and pred_read_q = '1' and
                                   pred_page_ok = '1' and fetch_bypass = '1' and
                                   unsigned(acc_addr) = pred_addr and
                                   pred_valid_bit_q = '1' and
                                   fetch_cache_tag_q = pred_phys_tag
                                then
                                    -- PREDICTED HIT: the line read at the
                                    -- step edge is the one wanted. Ready now;
                                    -- the CPU samples it next clock through
                                    -- the bypass, two clocks after that read.
                                    fetch_hit_pulse <= '1';
                                    rdy_q <= '1';
                                    fetch_bypass <= '1';
                                    if acc_opfetch = '1' and
                                       acc_addr(15 downto 0) = X"FF48"
                                    then
                                        dbg_ff48_source <= "001";
                                        dbg_ff48_source_data <=
                                            select_byte(fetch_cache_data_q,
                                                        unsigned(acc_addr(1 downto 0)));
                                    end if;
                                    pred_addr <= pred_addr + 1;
                                    mem_state <= state_ready;
                                else
                                -- All generic RAM reads pass through the
                                -- registered lookup state. The cache is
                                -- physically tagged, so ordinary MMU bank
                                -- changes naturally miss rather than needing
                                -- logical-address special cases here.
                                fetch_cache_rd_index <= next_addr(10 downto 2);
                                fetch_cache_lookup_ready <= '0';
                                mem_state <= state_fetch_lookup;
                                fetch_bypass <= '1';
                                end if;
                            else
                                mem_req_i.request <= '1';
                                mem_req_i.address <= next_addr;
                                mem_req_i.address(1 downto 0) <= "00";
                                mem_req_i.read_writen <= acc_read;
                                mem_req_i.byte_en <= byte_enable(next_addr(1 downto 0));
                                mem_req_i.data <= write_data(acc_d_out, next_addr(1 downto 0));
                                mem_state <= state_req;
                            end if;

                            -- WRITE-UPDATE. A generic CPU write no longer
                            -- invalidates its cache index: state_req patches
                            -- the byte into the line when the tag matches
                            -- (the speculative tag and data reads for this
                            -- address are stable by then, and the compare
                            -- stays out of the write launch cone). So the
                            -- pull after a push, the FAC after a store and
                            -- the variable after NEXT hit instead of paying
                            -- a DDR round trip: measured before this, the
                            -- BASIC loop missed about as often as it wrote.
                            if acc_read = '0' then
                                fetch_upd_pending <= '1';
                            end if;
                            end if;
                        end if;
                    end if;
                    end if;

                when state_private_wait =>
                    if pending_read = '1' then
                        mem_state <= state_private_read;
                    else
                        mem_state <= state_ready;
                    end if;

                when state_private_read =>
                    data_byte := private_rdata;
                    cpu_d_in <= data_byte;

                    mem_state <= state_ready;

                when state_fetch_lookup =>
                    -- Every looked-up program fetch re-arms the prediction
                    -- with its own translation.
                    if pending_vpa = '1' then
                        pred_addr <= unsigned(pending_cpu_addr) + 1;
                        pred_phys_tag <= pending_addr(25 downto 11);
                        pred_valid <= '1';
                    end if;
                    -- q already holds the line (speculative read, see
                    -- p_fetch_cache_ram): compare in this first clock.
                    if pending_fetch = '1' and
                          -- The data line was read at the logical index;
                          -- a relocated page must not hit.
                          unsigned(pending_cpu_addr(10 downto 2)) = pending_addr(10 downto 2) and
                          fetch_cache_valid(to_integer(pending_addr(10 downto 2))) = '1' and
                          fetch_cache_tag_q = pending_addr(25 downto 11)
                    then
                        cpu_d_in <= select_byte(fetch_cache_data_q, pending_low);
                        fetch_hit_pulse <= '1';
                        if pending_opfetch = '1' and
                           pending_cpu_addr(15 downto 0) = X"FF48"
                        then
                            dbg_ff48_source <= "010";
                            dbg_ff48_source_data <=
                                select_byte(fetch_cache_data_q, pending_low);
                        end if;
                        rdy_q <= '1';
                        pending_fetch <= '0';
                        fetch_cache_lookup_ready <= '0';
                        mem_state <= state_ready;
                    else
                        -- Launch a miss directly from the registered lookup
                        -- state. Same-cycle rack+dack is handled here rather
                        -- than forcing another state_req clock.
                        fetch_bypass <= '0';
                        mem_req_i.request <= '1';
                        mem_req_i.address <= pending_addr;
                        mem_req_i.address(1 downto 0) <= "00";
                        mem_req_i.read_writen <= '1';
                        mem_req_i.byte_en <= byte_enable(pending_low);

                        if mem_resp.rack_tag = g_mem_tag then
                            if mem_resp.dack_tag = g_mem_tag then
                                if pending_fetch = '1' then
                                    fetch_cache_fill_index <= pending_addr(10 downto 2);
                                    fetch_cache_fill_tag <= pending_addr(25 downto 11);
                                    fetch_cache_fill_data <= mem_resp.data;
                                    fetch_cache_fill_we <= '1';
                                end if;
                                fetch_cache_lookup_ready <= '0';
                                if pending_opfetch = '1' and
                                   pending_cpu_addr(15 downto 0) = X"FF48"
                                then
                                    dbg_ff48_source <= "011";
                                    dbg_ff48_source_data <=
                                        select_byte(mem_resp.data, pending_low);
                                end if;
                                mem_state <= state_read_complete;
                            else
                                fetch_cache_lookup_ready <= '0';
                                mem_state <= state_wait;
                            end if;
                        else
                            fetch_cache_lookup_ready <= '0';
                            mem_state <= state_req;
                        end if;
                    end if;

                when state_req =>
                    if pending_read = '0' and
                       pending_cpu_addr = X"0000A4" and
                       jiffy_critical = '1'
                    then
                        dbg_jiffy_a4 <= pending_wdata;
                    end if;
                    if pending_read = '0' and
                       pending_cpu_addr = X"001C01" and
                       dbg_jiffy_seen = '1' and dbg_payload_seen = '0'
                    then
                        dbg_payload_seen <= '1';
                        dbg_payload_data <= pending_wdata;
                        dbg_payload_a4 <= dbg_jiffy_a4;
                    end if;
                    if fetch_upd_pending = '1' then
                        fetch_upd_pending <= '0';
                        if unsigned(pending_cpu_addr(10 downto 2)) /= pending_addr(10 downto 2) then
                            -- Relocated page: the speculative reads used
                            -- the logical index. Fall back to invalidation.
                            invalidate_fetch := true;
                            invalidate_fetch_index := pending_addr(10 downto 2);
                        elsif fetch_cache_valid(to_integer(pending_addr(10 downto 2))) = '1' and
                              fetch_cache_tag_q = pending_addr(25 downto 11)
                        then
                            fetch_cache_fill_index <= pending_addr(10 downto 2);
                            fetch_cache_fill_tag <= pending_addr(25 downto 11);
                            fetch_cache_fill_data <= merge_byte(fetch_cache_data_q, pending_wdata, pending_low);
                            fetch_cache_fill_we <= '1';
                        else
                            invalidate_fetch := true;
                            invalidate_fetch_index := pending_addr(10 downto 2);
                        end if;
                    end if;
                    mem_req_i.request <= '1';
                    mem_req_i.address <= pending_addr;
                    mem_req_i.address(1 downto 0) <= "00";
                    mem_req_i.read_writen <= pending_read;
                    mem_req_i.byte_en <= byte_enable(pending_low);
                    mem_req_i.data <= write_data(pending_wdata, pending_low);

                    if mem_resp.rack_tag = g_mem_tag then
                        if pending_read = '0' then
                            -- Register the DRAM acknowledgement before it can
                            -- launch a host DMA cycle. This breaks the long
                            -- arbiter/controller-to-DMA-register timing path.
                            mem_state <= state_write_complete;
                        elsif mem_resp.dack_tag = g_mem_tag then
                            if pending_fetch = '1' then
                                fetch_cache_fill_index <= pending_addr(10 downto 2);
                                fetch_cache_fill_tag <= pending_addr(25 downto 11);
                                fetch_cache_fill_data <= mem_resp.data;
                                fetch_cache_fill_we <= '1';
                            end if;
                            mem_state <= state_read_complete;
                        else
                            mem_state <= state_wait;
                        end if;
                    end if;

                when state_write_complete =>
                    if pending_mirror = '1' then
                        mirror_addr := unsigned(pending_cpu_addr(15 downto 0));
                        -- Relocate the C128 bitmap matrix from $1C00-$1FFF
                        -- to $0C00-$0FFF by clearing bit 12, matching the
                        -- $D018 rewrite. Text and C64 modes keep the
                        -- original address.
                        if c_matrix_relocation and
                           c64_mode = '0' and vic_bmm = '1' and
                           pending_cpu_addr(15 downto 12) = X"1" and
                           pending_cpu_addr(11 downto 10) = "11"
                        then
                            mirror_addr(12) := '0';
                        end if;

                        mirror_uio := '0';
                        if pending_dma_io = '0' and
                           mirror_addr(15 downto 12) = X"D" and
                           host_c64 = '0'
                        then
                            mirror_uio := '1';
                        end if;

                        if mirror_combine_valid = '1' and
                           mirror_combine_addr = mirror_addr and
                           mirror_combine_io = pending_dma_io and
                           mirror_combine_uio = mirror_uio
                        then
                            -- Adjacent rewrite: retain only the newest value.
                            mirror_combine_data <= pending_wdata;
                            mirror_combine_age <= (others => '0');
                            combine_touched := true;
                            mirror_accepted := true;
                        elsif mirror_combine_valid = '0' then
                            mirror_combine_valid <= '1';
                            mirror_combine_addr <= mirror_addr;
                            mirror_combine_data <= pending_wdata;
                            mirror_combine_io <= pending_dma_io;
                            mirror_combine_uio <= mirror_uio;
                            mirror_combine_age <= (others => '0');
                            combine_touched := true;
                            mirror_accepted := true;
                        elsif mq_count < c_mq_depth then
                            -- A different address commits the previous final
                            -- value in program order and takes its place in the
                            -- combiner.
                            pending_mirror <= '0';
                            mq_push := true;
                            mq_addr(to_integer(mq_tail)) <= mirror_combine_addr;
                            mq_data(to_integer(mq_tail)) <= mirror_combine_data;
                            mq_io(to_integer(mq_tail)) <= mirror_combine_io;
                            mq_uio(to_integer(mq_tail)) <= mirror_combine_uio;
                            mirror_combine_addr <= mirror_addr;
                            mirror_combine_data <= pending_wdata;
                            mirror_combine_io <= pending_dma_io;
                            mirror_combine_uio <= mirror_uio;
                            mirror_combine_age <= (others => '0');
                            combine_touched := true;
                            mirror_accepted := true;
                        end if;

                        if mirror_accepted then
                            pending_mirror <= '0';
                            if pending_cpu_addr(15 downto 10) = "000111" then
                                dbg_mir_1c <= dbg_mir_1c + 1;
                            elsif pending_cpu_addr(15 downto 13) = "001" then
                                dbg_mir_20 <= dbg_mir_20 + 1;
                            end if;

                            mem_state <= state_ready;
                        else
                            mem_state <= state_mirror_enqueue_wait;
                        end if;
                    else
                        mem_state <= state_ready;
                    end if;

                when state_mirror_enqueue_wait =>
                    mirror_addr := unsigned(pending_cpu_addr(15 downto 0));
                    if c_matrix_relocation and
                       c64_mode = '0' and vic_bmm = '1' and
                       pending_cpu_addr(15 downto 12) = X"1" and
                       pending_cpu_addr(11 downto 10) = "11"
                    then
                        mirror_addr(12) := '0';
                    end if;

                    mirror_uio := '0';
                    if pending_dma_io = '0' and
                       mirror_addr(15 downto 12) = X"D" and
                       host_c64 = '0'
                    then
                        mirror_uio := '1';
                    end if;

                    if mirror_combine_valid = '1' and
                       mirror_combine_addr = mirror_addr and
                       mirror_combine_io = pending_dma_io and
                       mirror_combine_uio = mirror_uio
                    then
                        mirror_combine_data <= pending_wdata;
                        mirror_combine_age <= (others => '0');
                        combine_touched := true;
                        mirror_accepted := true;
                    elsif mirror_combine_valid = '0' then
                        mirror_combine_valid <= '1';
                        mirror_combine_addr <= mirror_addr;
                        mirror_combine_data <= pending_wdata;
                        mirror_combine_io <= pending_dma_io;
                        mirror_combine_uio <= mirror_uio;
                        mirror_combine_age <= (others => '0');
                        combine_touched := true;
                        mirror_accepted := true;
                    elsif mq_count < c_mq_depth then
                        mq_push := true;
                        mq_addr(to_integer(mq_tail)) <= mirror_combine_addr;
                        mq_data(to_integer(mq_tail)) <= mirror_combine_data;
                        mq_io(to_integer(mq_tail)) <= mirror_combine_io;
                        mq_uio(to_integer(mq_tail)) <= mirror_combine_uio;
                        mirror_combine_addr <= mirror_addr;
                        mirror_combine_data <= pending_wdata;
                        mirror_combine_io <= pending_dma_io;
                        mirror_combine_uio <= mirror_uio;
                        mirror_combine_age <= (others => '0');
                        combine_touched := true;
                        mirror_accepted := true;
                    end if;

                    if mirror_accepted then
                        pending_mirror <= '0';
                        if pending_cpu_addr(15 downto 10) = "000111" then
                            dbg_mir_1c <= dbg_mir_1c + 1;
                        elsif pending_cpu_addr(15 downto 13) = "001" then
                            dbg_mir_20 <= dbg_mir_20 + 1;
                        end if;
                        mem_state <= state_ready;
                    end if;

                when state_wait =>
                    if mem_resp.dack_tag = g_mem_tag then
                        if pending_fetch = '1' then
                            fetch_cache_fill_index <= pending_addr(10 downto 2);
                            fetch_cache_fill_tag <= pending_addr(25 downto 11);
                            fetch_cache_fill_data <= mem_resp.data;
                            fetch_cache_fill_we <= '1';
                        end if;
                        mem_state <= state_read_complete;
                    end if;

                when state_read_complete =>
                    cpu_d_in <= select_byte(mem_resp_data_q, pending_low);
                    if pending_opfetch = '1' and
                       pending_cpu_addr(15 downto 0) = X"FF48"
                    then
                        dbg_ff48_source <= "100";
                        dbg_ff48_source_data <=
                            select_byte(mem_resp_data_q, pending_low);
                    end if;
                    mem_state <= state_ready;

                when state_dma_req =>
                    -- Expansion-bus cycle. The request owner (process head)
                    -- issues it once any posted mirror write has been racked
                    -- and the host is stopped; io_req_active says it is on the
                    -- bus. Protocol (slot_master_v4): withdraw on rack; writes
                    -- rack when their physical bus phase starts and never
                    -- dack, while reads rack on capture and dack with data.
                    -- No timeout: the master has no abort path once a cycle is
                    -- committed.
                    if io_req_active = '0' then
                        null;   -- queued, or host not stopped: the owner starts it
                    elsif c128_stopped = '0' then
                        -- Master no longer holds the host off and would fake
                        -- acknowledges: withdraw; the owner re-issues later.
                        dma_req_i.request <= '0';
                        io_req_active <= '0';
                    elsif dma_resp.dack = '1' then
                        dma_req_i.request <= '0';
                        io_req_valid <= '0';
                        io_req_active <= '0';
                        data_byte := dma_resp.data;
                        if c64_mode = '1' and
                           pending_cpu_addr(23 downto 16) = X"00" and
                           pending_cpu_addr(15 downto 0) = X"D011"
                        then
                            data_byte(6 downto 0) := c64_vic_d011;
                        end if;
                        cpu_d_in <= data_byte;
                        -- READY AT DACK, NOT A CLOCK LATER.
                        -- state_ready normally spends its first clock letting
                        -- cpu_d_in settle. For this path the settle is free:
                        -- cpu_d_in is registered here, and the earliest the
                        -- 65816 can sample it is the next cpu_ce, which is at
                        -- least several clocks away. Costing a clock here is
                        -- what forced c_slow_ce_delay high enough to make the
                        -- REQUEST miss prepare_dma at cnt 23 - the residual
                        -- ~1.6 host clocks that hits reads and writes alike.
                        rdy_q <= '1';
                        if is_vdc_address(pending_cpu_addr) then
                            vdc_recover <= '1';
                        end if;
                        pending_dma_io <= '0';
                        mem_state <= state_ready;
                    elsif dma_resp.rack = '1' then
                        dma_req_i.request <= '0';
                        if pending_read = '0' then
                            io_req_valid <= '0';
                            io_req_active <= '0';
                            -- Arm the settle after a C64-mode $DC00 (PRA/
                            -- column-select) write, so only the dependent $DC01
                            -- (PRB/rows) keyboard read waits. CIA1 timers, ICR,
                            -- CIA2/JiffyDOS and VIC reads are never gated.
                            if c64_mode = '1' and io_req_io = '1' and
                               io_req_addr = X"DC00" then
                                io_settle_cnt <= c_cia_settle;
                            end if;
                            if is_vdc_address(pending_cpu_addr) then
                                vdc_recover <= '1';
                                -- PACE VDC WRITES, as the MMU writes are
                                -- paced: the real SuperCPU runs both as
                                -- 1 MHz host cycles. The shadow's font copy
                                -- is a tight loop of ~512 glyph writes at
                                -- 20 MHz, and a few were being dropped -
                                -- each glyph is written exactly once, so one
                                -- lost write corrupts that character
                                -- everywhere it appears. Measured on screen:
                                -- the boot banner was perfect except that
                                -- every 'O' and the 'V' of V7.0 rendered as
                                -- a solid block.
                                stall_cnt <= unsigned(mmu_stall);
                            end if;
                            pending_dma_io <= '0';
                            mem_state <= state_ready;
                        else
                            mem_state <= state_dma_wait;
                        end if;
                    end if;
                when state_dma_wait =>
                    if c128_stopped = '1' and dma_resp.dack = '1' then
                        io_req_valid <= '0';
                        io_req_active <= '0';
                        if is_vdc_address(pending_cpu_addr) then
                            vdc_recover <= '1';
                        end if;
                        data_byte := dma_resp.data;
                        if c64_mode = '1' and
                           pending_cpu_addr(23 downto 16) = X"00" and
                           pending_cpu_addr(15 downto 0) = X"D011"
                        then
                            data_byte(6 downto 0) := c64_vic_d011;
                        end if;
                        cpu_d_in  <= data_byte;
                        pending_dma_io <= '0';
                        mem_state <= state_ready;
                    end if;
                when state_vdc_read =>
                    -- Read one byte of VDC display RAM back to the CPU.
                    next_addr := unsigned(g_vdc_base(25 downto 0));
                    next_addr(15 downto 0)  := vdc_read_addr;

                    pending_low <= next_addr(1 downto 0);

                    mem_req_i.request <= '1';
                    mem_req_i.address <= next_addr;
                    mem_req_i.address(1 downto 0) <= "00";
                    mem_req_i.read_writen <= '1';
                    mem_req_i.byte_en <= "1111";

                    if mem_resp.rack_tag = g_mem_tag then
                        mem_state <= state_vdc_read_wait;
                    end if;

                when state_vdc_read_wait =>
                    if mem_resp.dack_tag = g_mem_tag then
                        mem_state <= state_vdc_read_complete;
                    end if;

                when state_vdc_read_complete =>
                    cpu_d_in <= select_byte(mem_resp_data_q, pending_low);
                    mem_state <= state_ready;

                when state_vdc_copy_rd =>
                    -- Read the next source byte for a block copy.
                    next_addr := unsigned(g_vdc_base(25 downto 0));
                    next_addr(15 downto 0)  := vdc_burst_src;

                    pending_low <= next_addr(1 downto 0);

                    mem_req_i.request <= '1';
                    mem_req_i.address <= next_addr;
                    mem_req_i.address(1 downto 0) <= "00";
                    mem_req_i.read_writen <= '1';
                    mem_req_i.byte_en <= "1111";

                    if mem_resp.rack_tag = g_mem_tag then
                        mem_state <= state_vdc_copy_wait;
                    end if;

                when state_vdc_copy_wait =>
                    if mem_resp.dack_tag = g_mem_tag then
                        mem_state <= state_vdc_copy_complete;
                    end if;

                when state_vdc_copy_complete =>
                    vdc_burst_data <= select_byte(mem_resp_data_q, pending_low);
                    vdc_burst_src  <= vdc_burst_src + 1;
                    mem_state <= state_vdc_burst;

                when state_vdc_burst =>
                    -- Write one byte of the block, then either continue or
                    -- finish. Bursting here rather than through state_req keeps
                    -- the CPU stalled for the whole operation, which is correct:
                    -- on real hardware the VDC is busy for its duration and the
                    -- KERNAL polls status bit 7 before touching it again.
                    next_addr := unsigned(g_vdc_base(25 downto 0));
                    next_addr(15 downto 0)  := vdc_burst_addr;

                    -- MARK THE PAGE DIRTY HERE TOO.
                    --
                    -- The R31 data-port write is not the only way display RAM
                    -- changes: VDC register 30 triggers a hardware BLOCK FILL
                    -- or COPY, and the C128 editor uses it constantly to clear
                    -- lines and to scroll. Those bytes reach the capture
                    -- buffer through this state, not through the register-31
                    -- path, so marking only that one left whole pages
                    -- unreported: firmware never blitted them and the real
                    -- screen kept its previous text until the two-second
                    -- forced re-send wiped it. That is the run of stray
                    -- characters that appeared and then vanished.
                    dirty_mark_addr <= vdc_burst_addr(15 downto 8);
                    dirty_mark_we <= '1';

                    mem_req_i.request <= '1';
                    mem_req_i.address <= next_addr;
                    mem_req_i.address(1 downto 0) <= "00";
                    mem_req_i.read_writen <= '0';
                    mem_req_i.byte_en <= byte_enable(next_addr(1 downto 0));
                    mem_req_i.data <= write_data(vdc_burst_data, next_addr(1 downto 0));

                    if mem_resp.rack_tag = g_mem_tag then
                        vdc_burst_addr <= vdc_burst_addr + 1;

                        if vdc_burst_count <= to_unsigned(1, vdc_burst_count'length) then
                            -- Done. The update address lands past the block, as
                            -- the real chip leaves it.
                            vdc_next_address := vdc_burst_addr + 1;
                            vdc_update_address <= vdc_next_address;
                            vdc_registers(18) <= std_logic_vector(vdc_next_address(15 downto 8));
                            vdc_registers(19) <= std_logic_vector(vdc_next_address(7 downto 0));
                            mem_state <= state_ready;
                        else
                            vdc_burst_count <= vdc_burst_count - 1;
                            if vdc_burst_copy = '1' then
                                mem_state <= state_vdc_copy_rd;
                            end if;
                        end if;
                    end if;

                when state_ready =>
                    -- HOLD THE READY WINDOW UNTIL THE CPU ACTUALLY CONSUMES IT.
                    --
                    -- cpu_rdy_in is asserted ONLY in this state, and the 65816
                    -- advances only on a clock where both RDY_IN and CE are
                    -- high (P65C816.vhd: EN <= RDY_IN and CE and not WAIExec
                    -- and not STPExec). There is no edge detector and no
                    -- sticky flag anywhere in that path, so a ready window
                    -- that closes before an enable arrives is LOST, not
                    -- delayed -- and the CPU then never advances, its
                    -- microcode outputs never change, mem_access stays
                    -- asserted, and state_idle re-issues the identical access
                    -- forever.
                    --
                    -- This once closed on the old half-rate enable, which was
                    -- correct only while that same signal drove CE. The moment
                    -- slow mode made CE one clock in 62, the window began being
                    -- torn down roughly thirty times before the CPU's enable
                    -- ever arrived, and POKE 53370,0 froze the machine
                    -- outright. Two different 1 MHz sources were tried on
                    -- hardware and both failed identically, because the pulse
                    -- source was never the problem.
                    --
                    -- Closing on cpu_ce is correct in BOTH modes by
                    -- construction: it is by definition the clock the CPU
                    -- consumes, whatever is driving it.
                    --
                    -- rdy_q is the registered RDY. A fetch-cache hit sets it
                    -- together with the transition (its data comes from the
                    -- cache output register); every other path spends this
                    -- first ready clock letting cpu_d_in settle, so that
                    -- source keeps two clocks before the 65816 samples it.
                    if stall_cnt /= 0 then
                        -- MMU-write pacing (see the mmu_stall port).
                        stall_cnt <= stall_cnt - 1;
                    elsif rdy_q = '0' then
                        rdy_q <= '1';
                    elsif cpu_ce = '1' then
                        rdy_q <= '0';
                        mem_state <= state_idle;
                    end if;
                end case;

                -- Commit at a real I/O ordering barrier, or after a bounded
                -- quiet time. A different-address write commits immediately
                -- in the states above. The explicit barrier avoids charging
                -- an ordinary VIC/CIA access for the full quiet interval.
                if not combine_touched and mirror_combine_valid = '1' then
                    if (mirror_barrier_wait or
                        mirror_combine_age = c_mirror_combine_age_max) and
                       mq_count < c_mq_depth and not mq_push
                    then
                        mq_push := true;
                        mq_addr(to_integer(mq_tail)) <= mirror_combine_addr;
                        mq_data(to_integer(mq_tail)) <= mirror_combine_data;
                        mq_io(to_integer(mq_tail)) <= mirror_combine_io;
                        mq_uio(to_integer(mq_tail)) <= mirror_combine_uio;
                        mirror_combine_valid <= '0';
                        mirror_combine_age <= (others => '0');
                    elsif mirror_combine_age /= c_mirror_combine_age_max then
                        mirror_combine_age <= mirror_combine_age + 1;
                    end if;
                end if;

                -- Queue bookkeeping, once, after every push/pop decision.
                if mq_push and not mq_pop then
                    mq_tail <= mq_tail + 1;
                    mq_count <= mq_count + 1;
                elsif mq_pop and not mq_push then
                    mq_head <= mq_head + 1;
                    mq_count <= mq_count - 1;
                elsif mq_push and mq_pop then
                    mq_tail <= mq_tail + 1;
                    mq_head <= mq_head + 1;
                end if;

                if flush_fetch then
                    fetch_valid_flush_req <= '1';
                    pred_valid <= '0';
                elsif invalidate_fetch then
                    fetch_valid_inv_req <= '1';
                    fetch_valid_inv_index <= invalidate_fetch_index;
                end if;
            end if;

            if running_i = '1' then
                tick_count <= tick_count + 1;
            else
                tick_count <= (others => '0');
            end if;
        end if;
    end process;
end architecture;

# The multicycle exceptions of quartus/ultimate-scpu128.sdc: the 65816 advances
# at most every second clock, and what it reads is stable for as long.
# (i_system.i_cpu is the RISC-V, which has no such exception.)
CPU = r"i_core\.i_cpu\.|^(p65c816|addrgen|mcode|alu|addsubbcd|bcdadder)(_[0-9a-f]+)?:"
DATA_IN = r"cpu_d_in|fetch_cache_data|fetch_bypass"
# Firmware sets debug_select in one bus access and reads the result in another,
# which fw_cpu keeps far enough apart.
DEBUG_IN, DEBUG_OUT = r"debug_sel", r"debug_data_q"
GROUPS = [
    ("65816 to itself", CPU, CPU, 2),
    # The tag memory shares its write-collision register with the data memory.
    # Nothing but cpu_d_in_mux leads from either to the 65816.
    ("read data to 65816", DATA_IN + r"|fetch_cache_tag_ram.*_TRELLIS_FF", CPU, 2),
    # Loaded only when the 65816 advances, like the 65816 itself.
    ("fetch snapshot", CPU + "|" + DATA_IN, r"dbg_bad_fetch_snapshot|dbg_bad_fetch_valid", 2),
    # Diagnostics only; a byte read while the 65816 advances may be torn.
    ("debug readout", DEBUG_IN + "|" + CPU, DEBUG_OUT, 2),
]

# For split_clock.py: registers that get two clocks among themselves, and the
# memory read ports that belong with them.
SLOW = "|".join((CPU, DATA_IN, DEBUG_IN, DEBUG_OUT, "dbg_bad_fetch_snapshot|dbg_bad_fetch_valid"))
SLOW_MEMORY_PORTS = [("fetch_cache_data_ram", "CLKB")]

CLOCKS = [
    (r"(^|\.)(mem_clock|eclk)(_main)?$", 5.0, "main"),
    (r"(^|\.)ctrl_clock(_main)?$", 10.0, "main"),
    (r"(^|\.)(sys_clock|cpu_clock)(_main)?$", 20.0, "main"),
    (r"(^|\.)jtck$", 40.0, "jtag"),
    (r"(^|\.)start_clock$", 100.0, "oscillator"),
    (r"^RMII_REFCLK$", 20.0, "reference"),
]
IGNORE = [
    ("aux_ctrl_reg", r"c64_rwn_|i_c64_write_handoff",
     "mode bits; the firmware changes them only while no bus cycle can be under way"),
    (r"c64_rwn_(start|clamp)_i_reg", "port_wr_hit_reg",
     "R/W in C64 mode; port_wr_hit watches C128 cycles, where R/W has another source"),
]
# nextpnr knows nothing of the phase between two clocks: the firmware brings the
# 50 MHz one to the 100 MHz one in steps of 0.2 ns, and stops two steps early.
CROSSING_MARGIN = 0.6
EARLIEST_CROSSING = 0.6
MAY_CROSS_EARLY = [
    ("unanswered_reg|i_read_watch", "unanswered_1x_reg|read_diag_1x_reg", "diagnosis, read when nothing moves"),
    (r"_buffer/CLKO", "testclk", "measures the phase of the clock itself"),
    ("in_toggle_reg|_tig_src_reg", "sync1_reg|_tig_dst_reg", "synchronisers, which expect any phase"),
    (r"mem_req_i_reg|i_once", r"i_half_rate\.req_2x_i_reg", "taken only on the mid edge, 10 ns later"),
    (r"i_half_rate\.(rdata_2x|dack_tag_2x)_reg", r"i_half_rate\.", "changes only on the mid edge"),
    (r"i_half_rate\.toggle_reg", r"i_half_rate\.", "read by the firmware, which repeats until it is right"),
]

# Delays to the expansion port, inside the FPGA only: nextpnr has no figures for
# the pads (about 1 ns in and 3.5 ns out). The Cyclone build allows less, 8.5 ns
# from PHI2 to release and 7.5 to 12 from registers, pads included. This chip's
# pins are too far apart for that, so C64 mode, which orders these edges finely,
# must be tuned on the board. These limits keep a build from drifting beyond
# what was tuned: one 5 ns tap of the hand-off or one 20 ns clock.
PIN = r"^SLOT_%s(\[\d+\])?\$tr_io/"
PINS = [
    ("PHI2 to bus release", PIN % "PHI2", PIN % "(ADDR|DATA|RWn|GAMEn)", 8.0),
    ("write hand-off to R/W", r"i_c64_write_handoff", PIN % "RWn", 7.0),
    ("write hand-off to data", r"i_c64_write_handoff", PIN % "DATA", 10.0),
    ("write hand-off to address", r"i_c64_write_handoff", PIN % "ADDR", 10.0),
    ("C64 write start to R/W", r"c64_rwn_(start|clamp)_i", PIN % "RWn", 7.0),
    ("any register to data", r".", PIN % "DATA", 16.5),
    ("any register to address", r".", PIN % "ADDR", 16.5),
    ("any register to R/W", r".", PIN % "RWn", 16.5),
]

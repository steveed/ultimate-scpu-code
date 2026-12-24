# The multicycle exceptions of quartus/ultimate-scpu128.sdc: the 65816 advances
# at most every second clock, and what it reads is stable for as long.
CPU = r"i_cpu\.|^(p65c816|addrgen|mcode|alu|addsubbcd|bcdadder)\w*:"
DATA_IN = r"cpu_d_in|fetch_cache_data|fetch_bypass"
# Firmware sets debug_select in one bus access and reads the result in another.
DEBUG_IN, DEBUG_OUT = r"debug_select", r"debug_data_q"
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

create_clock -name ref_clock -period 20.000 -waveform {0.000 10.000} [get_ports {RMII_REFCLK}]

derive_pll_clocks
set sys_clock "i_memphy|i_phy|i_pll|auto_generated|pll1|clk[0]"
set ddr2_read_clock "i_memphy|i_phy|i_pll|auto_generated|pll1|clk[3]"

create_generated_clock -name DDR2CLK -invert -source [get_pins {i_memphy|i_phy|i_clk_p|auto_generated|ddio_outa[0]|muxsel}] [get_ports SDRAM_CLK]

derive_clock_uncertainty

set_false_path -setup -fall_from [get_clocks DDR2CLK] -rise_to [get_clocks $ddr2_read_clock]
set_false_path -setup -rise_from [get_clocks DDR2CLK] -fall_to [get_clocks $ddr2_read_clock]
set_false_path -hold -rise_from [get_clocks DDR2CLK] -rise_to [get_clocks $ddr2_read_clock]
set_false_path -hold -fall_from [get_clocks DDR2CLK] -fall_to [get_clocks $ddr2_read_clock]
set_false_path -setup -fall_from [get_clocks $ddr2_read_clock] -rise_to [get_clocks $sys_clock]

set_input_delay -add_delay -max 0.7  -clock [get_clocks DDR2CLK] [get_ports -no_case "SDRAM_DQ[*] SDRAM_DM"]
set_input_delay -add_delay -min -0.5 -clock [get_clocks DDR2CLK] [get_ports -no_case "SDRAM_DQ[*] SDRAM_DM"]
set_input_delay -add_delay -max 0.7  -clock [get_clocks DDR2CLK] -clock_fall [get_ports -no_case "SDRAM_DQ[*] SDRAM_DM"]
set_input_delay -add_delay -min -0.5 -clock [get_clocks DDR2CLK] -clock_fall [get_ports -no_case "SDRAM_DQ[*] SDRAM_DM"]

set_output_delay -add_delay -max  0.3 -clock [get_clocks DDR2CLK] [get_ports -no_case "SDRAM_A* SDRAM_BA* SDRAM_RASn SDRAM_CASn SDRAM_WEn"]
set_output_delay -add_delay -min -0.3 -clock [get_clocks DDR2CLK] [get_ports -no_case "SDRAM_A* SDRAM_BA* SDRAM_RASn SDRAM_CASn SDRAM_WEn"]

set_net_delay -max -from {i_memphy|i_phy|i_data|auto_generated|dffe1a[0]} -to {SDRAM_DQ[0]~output} 3.6
set_net_delay -max -from {i_memphy|i_phy|i_data|auto_generated|dffe1a[1]} -to {SDRAM_DQ[1]~output} 3.6
set_net_delay -max -from {i_memphy|i_phy|i_data|auto_generated|dffe1a[2]} -to {SDRAM_DQ[2]~output} 3.6
set_net_delay -max -from {i_memphy|i_phy|i_data|auto_generated|dffe1a[3]} -to {SDRAM_DQ[3]~output} 3.6
set_net_delay -max -from {i_memphy|i_phy|i_data|auto_generated|dffe1a[4]} -to {SDRAM_DQ[4]~output} 3.6
set_net_delay -max -from {i_memphy|i_phy|i_data|auto_generated|dffe1a[5]} -to {SDRAM_DQ[5]~output} 3.6
set_net_delay -max -from {i_memphy|i_phy|i_data|auto_generated|dffe1a[6]} -to {SDRAM_DQ[6]~output} 3.6
set_net_delay -max -from {i_memphy|i_phy|i_data|auto_generated|dffe1a[7]} -to {SDRAM_DQ[7]~output} 3.6
set_net_delay -max -from {i_memphy|i_phy|i_data|auto_generated|dffe1a[8]} -to {SDRAM_DM~output} 3.6

foreach bit {0 1 2 3 4 5 6 7 9 10 11 12 13 14 15 16 18 19 20 21 22 23 24 25 27 28 29 30 31 32 33 34} {
    set_net_delay -max -from "ddr2_ctrl_fast:i_memphy|mem_io:i_phy|rdata_32[$bit]" -to "ddr2_ctrl_fast:i_memphy|mem_io:i_phy|rdata[$bit]" 1.0
}

set_false_path -from [get_ports {BUTTON[*]}]
set_false_path -from [get_ports {SLOT_RSTn SLOT_BA SLOT_RWn SLOT_DATA[*]}]
# SLOT_PHI2 is asynchronous to sys_clock, but its direct C64 bus-release path
# is a real electrical deadline. Keep synchronizer destinations false while
# requiring address/data, the low R/W driver, and /GAME to release promptly
# at the raw edge.
set_false_path -from [get_ports {SLOT_PHI2}] -to [all_registers]
set_max_delay 8.500 -from [get_ports {SLOT_PHI2}] -to [get_ports {SLOT_ADDR[*] SLOT_DATA[*] SLOT_RWn SLOT_GAMEn}]
# C64 write data now starts at drive_act, well before the legacy delayed data
# point. Bound both the captured byte and every registered contributor to the
# data-pin OE cone so a fitter seed cannot consume that added setup margin.
set_max_delay 10.500 -from [all_registers] -to [get_ports {SLOT_DATA[*]}]
set slot_data_out_regs [get_registers -nowarn {*slot_master_v4:i_master|DATA_out[*]}]
if {[get_collection_size $slot_data_out_regs] > 0} {
    # Keep this more-specific exception after the all-registers bound so it wins.
    set_max_delay 7.500 -from $slot_data_out_regs -to [get_ports {SLOT_DATA[*]}]
}
# The address byte is captured hundreds of nanoseconds before its output
# enable, but the enable cone was previously unconstrained and varied by seed.
# Bound both value and control contributors so the selected address-to-R/W
# ordering cannot be consumed by placement.
set_max_delay 12.000 -from [all_registers] -to [get_ports {SLOT_ADDR[*]}]
set slot_addr_out_regs [get_registers -nowarn {*slot_master_v4:i_master|addr_out[*]}]
if {[get_collection_size $slot_addr_out_regs] > 0} {
    set_max_delay 8.500 -from $slot_addr_out_regs -to [get_ports {SLOT_ADDR[*]}]
}
# The clean-immediate FSM build used rwn_out_i for the post-fall C64 clamp, but
# its unconstrained C128-mux path took 10.6 ns to reach the pin. Keep the same
# state transition and bound its new direct C64-only route.
set c64_rwn_clamp_regs [get_registers -nowarn {*slot_master_v4:i_master|c64_rwn_clamp_i}]
if {[get_collection_size $c64_rwn_clamp_regs] > 0} {
    set_max_delay 7.500 -from $c64_rwn_clamp_regs -to [get_ports {SLOT_RWn}]
}
# The fine C64 sweep launches the write assertion from the phase-locked
# 125 MHz domain. Bound that active-phase route independently from the
# 62.5 MHz post-write release clamp above.
set c64_rwn_start_regs [get_registers -nowarn {*slot_master_v4:i_master|c64_rwn_start_i}]
if {[get_collection_size $c64_rwn_start_regs] > 0} {
    set_max_delay 7.500 -from $c64_rwn_start_regs -to [get_ports {SLOT_RWn}]
}
# Bound the registered post-fall handoff through the final pin LUTs. These
# paths define the low-to-high R/W edge and the later address/data release;
# leaving either to seed-dependent routing would defeat the ordered guard.
set c64_handoff_regs [get_registers -nowarn {*c64_write_handoff:i_c64_write_handoff|*}]
if {[get_collection_size $c64_handoff_regs] > 0} {
    # R/W has the tight bound because its high edge must precede bus release.
    # Address uses one more final LUT level than data; its later release only
    # increases the guaranteed high-before-release guard.
    set_max_delay 8.000 -from $c64_handoff_regs -to [get_ports {SLOT_RWn}]
    set_max_delay 7.500 -from $c64_handoff_regs -to [get_ports {SLOT_DATA[*]}]
    set_max_delay 10.000 -from $c64_handoff_regs -to [get_ports {SLOT_ADDR[*]}]
}
set_false_path -to [get_keepers {*_tig}]
set_false_path -to [get_keepers {*synchroniser:*_tig*}]
set_false_path -to [get_keepers {*synchronizer_gzw:*_tig*}]
set_false_path -to [get_keepers {*level_synchronizer:*|sync1}]
set_false_path -to [get_keepers {*pulse_synchronizer:*|sync1}]

# Diagnostic-only Mario VSP observer: d011_meta is the first stage of a
# level synchronizer from the 250 MHz physical-write domain into sys_clock.
set_false_path -to [get_registers {*vsp_irq_observer:i_vsp_irq_observer|d011_meta}]
set_false_path -to [get_keepers {*altera_std_synchronizer:*|din_s1}]
set_false_path -from [get_keepers {**}] -to [get_keepers {*phasedone_state*}]
set_false_path -from [get_keepers {**}] -to [get_keepers {*internal_phasestep*}]

set scpu_cpu_regs [get_registers -nowarn {*scpu128_core:i_core|P65C816:i_cpu|*}]
if {[get_collection_size $scpu_cpu_regs] > 0} {
    set_multicycle_path -setup -end -from $scpu_cpu_regs -to $scpu_cpu_regs 2
    set_multicycle_path -hold  -end -from $scpu_cpu_regs -to $scpu_cpu_regs 1
    # Two-cycle data sources into the 65816: cpu_d_in (ready waits one clock
    # after it is written), the fetch-cache RAM (its "output register" is the
    # M9K address register with an asynchronous read, so name the RAM cell;
    # the address is stable from the lookup clock and the CPU samples one
    # clock after the hit) and the bypass select (changes >= 2 clocks early).
    set scpu_din [get_registers -nowarn {*scpu128_core:i_core|cpu_d_in* *scpu128_core:i_core|*fetch_cache_data_ram* *scpu128_core:i_core|fetch_bypass*}]
    if {[get_collection_size $scpu_din] > 0} {
        set_multicycle_path -setup -end -from $scpu_din -to $scpu_cpu_regs 2
        set_multicycle_path -hold  -end -from $scpu_din -to $scpu_cpu_regs 1
    }
}

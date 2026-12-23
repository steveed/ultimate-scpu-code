# Qsys/Platform Designer component for flash_spi: a STRUCTURALLY READ-ONLY Avalon-MM SPI
# master used by the SCPU128 persistent-boot loader to read the Ultimate-II+ Bank-1
# config flash. See flash_spi.vhd for the safety contract (opcode whitelist 0x9F/0x03,
# guarded SEL/SELCK, no erase/program path). Word-addressed, 32-bit, 0 wait / 0 read
# latency. The physical pins leave through a conduit the top level owns and clamps.
#
# NOTE: the _hw.tcl API version is pinned to 16.0 deliberately. Under Quartus 18.1,
# requesting "qsys 17.0"/"18.1" here makes this component SILENTLY fail to register
# (qsys-script prints only "No module type named flash_spi", no load error); 16.0 is the
# newest API version that registers cleanly. This is separate from the SYSTEM script
# (create_nios.tcl), which correctly uses "qsys 18.1".
package require -exact qsys 16.0

# -----------------------------------------------------------------------------
# module
# -----------------------------------------------------------------------------
set_module_property NAME                         flash_spi
set_module_property VERSION                      1.0
set_module_property DISPLAY_NAME                 "Flash SPI (Bank-1 read-only)"
set_module_property DESCRIPTION                  "Read-only Avalon-MM SPI master for reading the UII+ Bank-1 config flash (SCPU128 persistent boot)"
set_module_property GROUP                        "SCPU128"
set_module_property AUTHOR                        "SCPU128"
set_module_property INTERNAL                      false
set_module_property OPAQUE_ADDRESS_MAP           true
set_module_property INSTANTIATE_IN_SYSTEM_MODULE true
set_module_property EDITABLE                      false
set_module_property REPORT_TO_TALKBACK           false
set_module_property ALLOW_GREYBOX_GENERATION     false
set_module_property REPORT_HIERARCHY             false

# -----------------------------------------------------------------------------
# filesets: the single RTL file is the synthesis + simulation top of this component
# -----------------------------------------------------------------------------
add_fileset QUARTUS_SYNTH QUARTUS_SYNTH generate_synth
set_fileset_property QUARTUS_SYNTH TOP_LEVEL flash_spi
set_fileset_property QUARTUS_SYNTH ENABLE_RELATIVE_INCLUDE_PATHS false
set_fileset_property QUARTUS_SYNTH ENABLE_FILE_OVERWRITE_MODE false
proc generate_synth { entityName } {
    add_fileset_file flash_spi.vhd VHDL PATH flash_spi.vhd TOP_LEVEL_FILE
}

add_fileset SIM_VHDL SIM_VHDL generate_sim
set_fileset_property SIM_VHDL TOP_LEVEL flash_spi
proc generate_sim { entityName } {
    add_fileset_file flash_spi.vhd VHDL PATH flash_spi.vhd
}

# -----------------------------------------------------------------------------
# parameters
# -----------------------------------------------------------------------------
add_parameter          g_half_ticks NATURAL 4
set_parameter_property g_half_ticks DEFAULT_VALUE 4
set_parameter_property g_half_ticks DISPLAY_NAME "SCK half-period (sysclks)"
set_parameter_property g_half_ticks DESCRIPTION  "System clocks per SCK half-period; must be even and >= 2. SCK = clk / (2*g_half_ticks)."
set_parameter_property g_half_ticks ALLOWED_RANGES {2 4 6 8 10 12 16 32}
set_parameter_property g_half_ticks HDL_PARAMETER true

# -----------------------------------------------------------------------------
# clock / reset
# -----------------------------------------------------------------------------
add_interface        clock clock sink
set_interface_property clock clockRate 0
set_interface_property clock ENABLED true
add_interface_port   clock clock clk Input 1

add_interface        reset reset sink
set_interface_property reset associatedClock clock
set_interface_property reset synchronousEdges DEASSERT
add_interface_port   reset reset reset Input 1

# -----------------------------------------------------------------------------
# Avalon-MM slave s0 : word 0 CTRL, word 1 DATA, word 2 STATUS (combinational read)
# -----------------------------------------------------------------------------
add_interface        s0 avalon slave
set_interface_property s0 addressUnits WORDS
set_interface_property s0 associatedClock clock
set_interface_property s0 associatedReset reset
set_interface_property s0 bitsPerSymbol 8
set_interface_property s0 burstOnBurstBoundariesOnly false
set_interface_property s0 burstcountUnits WORDS
set_interface_property s0 explicitAddressSpan 0
set_interface_property s0 holdTime 0
set_interface_property s0 linewrapBursts false
set_interface_property s0 maximumPendingReadTransactions 0
set_interface_property s0 maximumPendingWriteTransactions 0
set_interface_property s0 readLatency 0
set_interface_property s0 readWaitTime 0
set_interface_property s0 setupTime 0
set_interface_property s0 timingUnits Cycles
set_interface_property s0 writeWaitTime 0
add_interface_port   s0 address   address   Input  2
add_interface_port   s0 read      read      Input  1
add_interface_port   s0 write     write     Input  1
add_interface_port   s0 writedata writedata Input  32
add_interface_port   s0 readdata  readdata  Output 32

# -----------------------------------------------------------------------------
# conduit spi : the physical flash pins, exported to the top level (which clamps
# them inactive once the handoff gate opens)
# -----------------------------------------------------------------------------
add_interface        spi conduit end
set_interface_property spi associatedClock clock
set_interface_property spi associatedReset reset
add_interface_port   spi spi_csn     csn   Output 1
add_interface_port   spi spi_sck     sck   Output 1
add_interface_port   spi spi_mosi    mosi  Output 1
add_interface_port   spi spi_miso    miso  Input  1
add_interface_port   spi flash_sel   sel   Output 1
add_interface_port   spi flash_selck selck Output 1

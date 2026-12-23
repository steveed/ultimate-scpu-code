package require -exact qsys 18.1

create_system ultimate_scpu_nios
set_project_property DEVICE_FAMILY "Cyclone IV E"
set_project_property DEVICE EP4CE22F17C8
set_project_property HIDE_FROM_IP_CATALOG false

add_instance clk_0 clock_source 18.1
# sys_clock is the PLL's 62.5 MHz output (50 MHz * 5 / 4), not 50 MHz; the Qsys clock
# metadata must match so Nios/peripheral timing and any clock-derived divider are right.
set_instance_parameter_value clk_0 clockFrequency 62500000
set_instance_parameter_value clk_0 clockFrequencyKnown true
set_instance_parameter_value clk_0 resetSynchronousEdges DEASSERT

add_instance cpu altera_nios2_gen2 18.1
set_instance_parameter_value cpu impl Tiny
# RESET slave = boot_memory (the flash-boot loader) at 0x00020000. The loader's mem-init
# HEX is baked into boot_memory in the SAME build that sets this (see quartus/Makefile
# `bake`), so the Nios never resets into blank RAM. The EXCEPTION slave stays at
# onchip_memory 0x20: the loader runs with interrupts disabled and raises no exception,
# and after it copies the runtime to on-chip 0 and jumps there, 0x20 is the runtime's own
# handler.
set_instance_parameter_value cpu resetSlave boot_memory.s1
set_instance_parameter_value cpu resetOffset 0
set_instance_parameter_value cpu exceptionSlave onchip_memory.s1
set_instance_parameter_value cpu exceptionOffset 32

add_instance onchip_memory altera_avalon_onchip_memory2 18.1
set_instance_parameter_value onchip_memory memorySize 32768
set_instance_parameter_value onchip_memory dataWidth 32
set_instance_parameter_value onchip_memory initMemContent true
set_instance_parameter_value onchip_memory useNonDefaultInitFile false
set_instance_parameter_value onchip_memory writable true

# Boot RAM (0x00020000): holds the flash-boot loader and is the Nios RESET slave (above).
# Connected to BOTH CPU masters so the loader executes + uses its stack here without
# depending on the on-chip runtime RAM at 0 that it overwrites. initMemContent=true loads
# ultimate_scpu_nios_boot_memory.hex, which the build overwrites with the loader HEX
# (firmware/loader) via the quartus/Makefile `bake` step -- these move together so no
# intermediate RBF resets into blank RAM. Runtime RAM stays at 0 and is the exception slave.
add_instance boot_memory altera_avalon_onchip_memory2 18.1
set_instance_parameter_value boot_memory memorySize 8192
set_instance_parameter_value boot_memory dataWidth 32
set_instance_parameter_value boot_memory initMemContent true
set_instance_parameter_value boot_memory useNonDefaultInitFile false
set_instance_parameter_value boot_memory writable true

add_instance jtag_uart altera_avalon_jtag_uart 18.1

add_instance sysid altera_avalon_sysid_qsys 18.1
set_instance_parameter_value sysid id 1396916309

add_instance led_pio altera_avalon_pio 18.1
set_instance_parameter_value led_pio width 1
set_instance_parameter_value led_pio direction Output
set_instance_parameter_value led_pio resetValue 0

# Fail-closed slot-driver gate. resetValue 0 = closed (slot drivers released) from FPGA
# reset and throughout the loader; ONLY the loader writes 1, after every check succeeds
# and immediately before jumping to runtime. The top-level clamp turns this into the
# actual host-output enable (SLOT_BUFFER_ENn=1 while closed, plus explicit release of
# GAME/EXROM/DMA/NMI and the oc_pusher pins).
add_instance gate_pio altera_avalon_pio 18.1
set_instance_parameter_value gate_pio width 1
set_instance_parameter_value gate_pio direction Output
set_instance_parameter_value gate_pio resetValue 0

add_instance fw_bridge altera_avalon_mm_bridge 18.1
set_instance_parameter_value fw_bridge DATA_WIDTH 32
set_instance_parameter_value fw_bridge ADDRESS_WIDTH 26
set_instance_parameter_value fw_bridge USE_AUTO_ADDRESS_WIDTH 0
set_instance_parameter_value fw_bridge MAX_PENDING_RESPONSES 1
set_instance_parameter_value fw_bridge PIPELINE_COMMAND 0
set_instance_parameter_value fw_bridge PIPELINE_RESPONSE 0

# Read-only SPI master for the loader to read the Bank-1 config flash (custom IP in
# ip/flash_spi/). Structurally read-only (opcode whitelist 0x9F/0x03, guarded SEL/SELCK,
# no erase/program path). The spi conduit exits to the top, which clamps it inactive once
# the handoff gate opens so runtime firmware can never reach the flash.
add_instance flash_spi_0 flash_spi 1.0
set_instance_parameter_value flash_spi_0 g_half_ticks 4

add_connection clk_0.clk cpu.clk
add_connection clk_0.clk onchip_memory.clk1
add_connection clk_0.clk jtag_uart.clk
add_connection clk_0.clk sysid.clk
add_connection clk_0.clk led_pio.clk
add_connection clk_0.clk gate_pio.clk
add_connection clk_0.clk boot_memory.clk1
add_connection clk_0.clk fw_bridge.clk
add_connection clk_0.clk flash_spi_0.clock

add_connection clk_0.clk_reset cpu.reset
add_connection clk_0.clk_reset onchip_memory.reset1
add_connection clk_0.clk_reset jtag_uart.reset
add_connection clk_0.clk_reset sysid.reset
add_connection clk_0.clk_reset led_pio.reset
add_connection clk_0.clk_reset gate_pio.reset
add_connection clk_0.clk_reset boot_memory.reset1
add_connection clk_0.clk_reset fw_bridge.reset
add_connection clk_0.clk_reset flash_spi_0.reset

add_connection cpu.instruction_master onchip_memory.s1
set_connection_parameter_value cpu.instruction_master/onchip_memory.s1 baseAddress 0x00000000
add_connection cpu.instruction_master boot_memory.s1
set_connection_parameter_value cpu.instruction_master/boot_memory.s1 baseAddress 0x00020000
add_connection cpu.instruction_master cpu.debug_mem_slave
set_connection_parameter_value cpu.instruction_master/cpu.debug_mem_slave baseAddress 0x00010000

add_connection cpu.data_master onchip_memory.s1
set_connection_parameter_value cpu.data_master/onchip_memory.s1 baseAddress 0x00000000
add_connection cpu.data_master jtag_uart.avalon_jtag_slave
set_connection_parameter_value cpu.data_master/jtag_uart.avalon_jtag_slave baseAddress 0x00008000
add_connection cpu.data_master sysid.control_slave
set_connection_parameter_value cpu.data_master/sysid.control_slave baseAddress 0x00008020
add_connection cpu.data_master led_pio.s1
set_connection_parameter_value cpu.data_master/led_pio.s1 baseAddress 0x00008030
add_connection cpu.data_master gate_pio.s1
set_connection_parameter_value cpu.data_master/gate_pio.s1 baseAddress 0x00008060
add_connection cpu.data_master flash_spi_0.s0
set_connection_parameter_value cpu.data_master/flash_spi_0.s0 baseAddress 0x00008040
add_connection cpu.data_master boot_memory.s1
set_connection_parameter_value cpu.data_master/boot_memory.s1 baseAddress 0x00020000
add_connection cpu.data_master fw_bridge.s0
set_connection_parameter_value cpu.data_master/fw_bridge.s0 baseAddress 0x04000000
add_connection cpu.data_master cpu.debug_mem_slave
set_connection_parameter_value cpu.data_master/cpu.debug_mem_slave baseAddress 0x00010000

add_connection cpu.irq jtag_uart.irq
set_connection_parameter_value cpu.irq/jtag_uart.irq irqNumber 0

add_interface clk clock sink
set_interface_property clk EXPORT_OF clk_0.clk_in
add_interface reset reset sink
set_interface_property reset EXPORT_OF clk_0.clk_in_reset
add_interface led conduit end
set_interface_property led EXPORT_OF led_pio.external_connection
add_interface gate conduit end
set_interface_property gate EXPORT_OF gate_pio.external_connection
add_interface flash conduit end
set_interface_property flash EXPORT_OF flash_spi_0.spi
add_interface fw avalon master
set_interface_property fw EXPORT_OF fw_bridge.m0

set_interconnect_requirement {$system} qsys_mm.maxAdditionalLatency 1
set_interconnect_requirement {$system} qsys_mm.insertDefaultSlave false

save_system ultimate_scpu_nios.qsys

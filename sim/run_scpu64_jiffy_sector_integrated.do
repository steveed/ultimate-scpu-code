transcript on
if {[file exists work]} { vdel -lib work -all }
vlib work
vcom -2008 ../quartus/rtl/cart_bus/dma_bus_pkg.vhd
vcom -2008 ../quartus/rtl/bus/mem_bus_pkg.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/P65816_pkg.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/BCDAdder.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/AddSubBCD.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/ALU.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/AddrGen.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/MCode.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/P65C816.vhd
vcom -2008 ../quartus/rtl/memory/dpram.vhd
vcom -2008 ../quartus/rtl/memory/spram.vhd
vcom -2008 ../quartus/rtl/scpu128/scpu128_core.vhd
vcom -2008 ../quartus/rtl/scpu128/jiffy_timing_guard.vhd
vcom -2008 ../quartus/rtl/cart_bus/slot_master_v4.vhd
vcom -2008 tb_scpu64_jiffy_sector_integrated.vhd
vsim -c work.tb_scpu64_jiffy_sector_integrated
run -all
quit -f

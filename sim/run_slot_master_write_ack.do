transcript on
if {[file exists work]} { vdel -lib work -all }
vlib work
vcom -2008 ../quartus/rtl/cart_bus/dma_bus_pkg.vhd
vcom -2008 ../quartus/rtl/cart_bus/slot_master_v4.vhd
vcom -2008 tb_slot_master_write_ack.vhd
vsim -c work.tb_slot_master_write_ack
run -all
quit -f

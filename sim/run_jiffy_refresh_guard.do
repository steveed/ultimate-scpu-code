transcript on
if {[file exists work]} { vdel -lib work -all }
vlib work
vcom -2008 ../quartus/rtl/scpu128/jiffy_timing_guard.vhd
vcom -2008 ../quartus/rtl/cart_bus/dma_refresh_interlock.vhd
vcom -2008 tb_jiffy_refresh_guard.vhd
vsim -c work.tb_jiffy_refresh_guard
run 20 us
quit -f

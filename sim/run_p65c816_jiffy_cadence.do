transcript on
if {[file exists work]} { vdel -lib work -all }
vlib work

vcom -2008 ../quartus/rtl/cpu/p65c816/P65816_pkg.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/BCDAdder.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/AddSubBCD.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/ALU.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/AddrGen.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/MCode.vhd
vcom -2008 ../quartus/rtl/cpu/p65c816/P65C816.vhd
vcom -2008 tb_p65c816_jiffy_cadence.vhd
vsim -c work.tb_p65c816_jiffy_cadence
run 20 us
quit -f

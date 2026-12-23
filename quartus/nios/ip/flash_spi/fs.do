transcript off
if {[file exists work_fs]} { vdel -lib work_fs -all }
vlib work_fs
vmap work work_fs
vcom -2008 -work work_fs flash_spi.vhd tb_flash_spi.vhd
vsim -c work_fs.tb_flash_spi
run -all
quit -f

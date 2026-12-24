# Runs inside the container, from lattice/.
B    := build/listen
GHDL := --std=08 --workdir=$(B) -P$(B)
SRC  := listen/bus_listener.vhd listen/u2pl_listen_top.vhd

all: $(B)/listen.bit $(B)/drivers.txt

$(B)/listen.v: $(SRC) rtl/common/ecp5u_components.vhd
	mkdir -p $(B)
	ghdl -a --std=08 --workdir=$(B) --work=ECP5U rtl/common/ecp5u_components.vhd
	ghdl -a $(GHDL) $(SRC)
	ghdl --synth $(GHDL) -Wno-binding --out=verilog u2pl_listen_top > $@.tmp && mv $@.tmp $@

$(B)/listen.json: $(B)/listen.v
	yosys -q -l $(B)/yosys.log -p "read_verilog $<; synth_ecp5 -top u2pl_listen_top -json $@"

$(B)/listen.config: $(B)/listen.json listen/listen.lpf
	nextpnr-ecp5 --25k --package CABGA256 --speed 6 --seed 1 --json $< \
	    --lpf listen/listen.lpf --textcfg $@ -l $(B)/nextpnr.log -q

$(B)/listen.bit: $(B)/listen.config
	ecppack --idcode 0x41111043 $< $@

# Same pins as the probe, which never drives the port.
$(B)/drivers.txt: $(B)/listen.bit tools/check_drivers.py listen/listen.lpf probe/drivers.txt
	ecpunpack $< $(B)/unpacked.config
	python3 tools/check_drivers.py $(B)/unpacked.config $(B)/listen.config listen/listen.lpf \
	    probe/drivers.txt > $@.tmp; r=$$?; cat $@.tmp; [ $$r = 0 ] && mv $@.tmp $@

.PHONY: all sim
sim: sim/jtagg_model.vhd listen/bus_listener.vhd listen/sim/tb_listen.vhd
	mkdir -p $(B)/sim
	ghdl -a --std=08 --workdir=$(B)/sim $^
	cd $(B)/sim && ghdl -e --std=08 tb_listen && ./tb_listen --ieee-asserts=disable --stop-time=20ms | tee run.log && grep -q PASS run.log

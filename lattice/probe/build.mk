# Runs inside the container, from lattice/.
B := build/probe
all: $(B)/u2pl_probe.bit $(B)/drivers.txt

$(B)/u2pl_probe.v: probe/u2pl_probe_top.vhd
	mkdir -p $(B)
	ghdl -a --std=08 --workdir=$(B) $<
	ghdl --synth --std=08 --workdir=$(B) --out=verilog u2pl_probe_top > $@.tmp && mv $@.tmp $@

$(B)/u2pl_probe.json: $(B)/u2pl_probe.v
	yosys -q -l $(B)/yosys.log -p "read_verilog $<; synth_ecp5 -top u2pl_probe_top -json $@"

$(B)/u2pl_probe.config: $(B)/u2pl_probe.json probe/u2pl_probe.lpf
	nextpnr-ecp5 --25k --package CABGA256 --speed 6 --seed 1 --json $< \
	    --lpf probe/u2pl_probe.lpf --textcfg $@ -l $(B)/nextpnr.log -q

$(B)/u2pl_probe.bit: $(B)/u2pl_probe.config
	ecppack --idcode 0x41111043 $< $@

# Independent safety check on the packed bitstream: which pins can it drive?
$(B)/drivers.txt: $(B)/u2pl_probe.bit tools/check_drivers.py probe/u2pl_probe.lpf probe/drivers.txt
	ecpunpack $< $(B)/unpacked.config
	python3 tools/check_drivers.py $(B)/unpacked.config $(B)/u2pl_probe.config probe/u2pl_probe.lpf \
	    probe/drivers.txt > $@.tmp; \
	    r=$$?; cat $@.tmp; [ $$r = 0 ] && mv $@.tmp $@

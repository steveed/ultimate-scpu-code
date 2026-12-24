# Runs inside the container, from lattice/.
B    := build/memtest
SEED ?= 1
R    := riscv64-unknown-elf-
UP   := rtl/upstream
LPF  := probe/u2pl_probe.lpf memtest/sdram.lpf
GHDL := --std=08 -frelaxed --workdir=$(B) -P$(B)

# $(call up,...) are upstream files as they are, $(call compat,...) rewritten for GHDL.
up     = $(patsubst %,$(UP)/%.vhd,$(1))
compat = $(patsubst %,$(B)/compat/%.vhd,$(1))

CPU := $(call up,mem_bus_pkg io_bus_pkg alu_pkg core_pkg level_synchronizer \
         pulse_synchronizer synchronizer_gzw sync_fifo mem_bus_arbiter_pri_32 \
         io_bus_bridge2 dsram gprf alu_logical alu_branch multiply csr) \
       $(call compat,decode_comb) $(call up,decode) $(call compat,fetch execute) \
       $(call up,writeback core icache bus_converter) \
       $(B)/bootrom_pkg.vhd rtl/common/bootrom.vhd $(call up,rvlite_wrapper) \
       rtl/common/jtag_mailbox.vhd memtest/memtest_cpu.vhd
DDR := rtl/common/pll1.vhd rtl/common/mem_sync.vhd $(call up,half_cycle_delay) \
       $(call compat,ddr2_ctrl_logic) rtl/common/mem_io.vhd \
       $(call up,ddr2_ctrl memreq_halfrate2 startup)
SRC := $(CPU) $(DDR) memtest/u2pl_memtest_top.vhd

all: $(B)/memtest.bit $(B)/drivers.txt

$(B)/fw.elf: memtest/fw/start.S memtest/fw/main.c memtest/fw/link.ld
	mkdir -p $(B)
	$(R)gcc -march=rv32i -mabi=ilp32 -Os -Wall -Wextra -ffreestanding -nostdlib -static \
	    -fno-delete-null-pointer-checks -fno-jump-tables -msmall-data-limit=0 \
	    -T memtest/fw/link.ld -o $@ memtest/fw/start.S memtest/fw/main.c
	$(R)size $@
	@# The boot memory has no byte enables.
	! $(R)objdump -d $@ | grep -E '\bs[bh]\b.*\((sp|gp|s0)\)'

$(B)/bootrom_pkg.vhd: $(B)/fw.elf memtest/fw/bin2vhdl.py
	$(R)objcopy -O binary -j .text $< $(B)/fw.bin
	python3 memtest/fw/bin2vhdl.py $(B)/fw.bin > $@

$(B)/compat/%.vhd: $(UP)/%.vhd tools/ghdl_compat.py
	mkdir -p $(@D)
	python3 tools/ghdl_compat.py $< > $@.tmp && mv $@.tmp $@

$(B)/memtest.v: $(SRC) rtl/common/ecp5u_components.vhd
	ghdl -a --std=08 --workdir=$(B) --work=ECP5U rtl/common/ecp5u_components.vhd
	ghdl -a $(GHDL) $(SRC)
	ghdl --synth $(GHDL) -Wno-binding --out=verilog u2pl_memtest_top > $@.tmp && mv $@.tmp $@

$(B)/memtest.json: $(B)/memtest.v
	yosys -q -l $(B)/yosys.log -p "read_verilog $<; synth_ecp5 -top u2pl_memtest_top -json $@; stat"

$(B)/memtest.lpf: $(LPF)
	cat $^ > $@

$(B)/memtest.config: $(B)/memtest.json $(B)/memtest.lpf
	nextpnr-ecp5 --25k --package CABGA256 --speed 6 --seed $(SEED) --json $< \
	    --lpf $(B)/memtest.lpf --textcfg $@ -l $(B)/nextpnr.log -q

$(B)/memtest.bit: $(B)/memtest.config
	ecppack --idcode 0x41111043 $< $@

$(B)/drivers.txt: $(B)/memtest.bit tools/check_drivers.py memtest/drivers.txt
	ecpunpack $< $(B)/unpacked.config
	python3 tools/check_drivers.py $(B)/unpacked.config $(B)/memtest.config $(B)/memtest.lpf \
	    memtest/drivers.txt > $@.tmp; r=$$?; cat $@.tmp; [ $$r = 0 ] && mv $@.tmp $@

# CPU, firmware and mailbox against a model of the controller, once clean and
# once with a faulty memory that the test must catch.
SIMS := $(addprefix $(B)/sim/fault,0 1 2)
sim: $(SIMS)

$(B)/sim/tb_memtest: $(CPU) sim/jtagg_model.vhd memtest/sim/tb_memtest.vhd
	mkdir -p $(B)/sim
	ghdl -a --std=08 -frelaxed --workdir=$(B)/sim $^
	cd $(B)/sim && ghdl -e --std=08 -frelaxed tb_memtest

.PHONY: all sim $(SIMS)
$(SIMS): $(B)/sim/fault%: $(B)/sim/tb_memtest
	cd $(B)/sim && ./tb_memtest -gg_fault=$* --ieee-asserts=disable

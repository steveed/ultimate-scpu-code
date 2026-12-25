# Runs inside the container, from lattice/. The repository is mounted read-only
# at /repo for the sources that the Lattice build shares with the Cyclone one.
B    := build/scpu
SEEDS := 1 2 3 4 5 6 7 8 9 10 11 12
Q    := /repo/quartus/rtl
GHDL := --std=08 -frelaxed
export PYTHONDONTWRITEBYTECODE := 1

# Quartus sources, passed through tools/quartus_compat.py.
quartus = $(patsubst %,$(B)/quartus/%.vhd,$(1))
CORE := $(call quartus,bus/io_bus_pkg bus/mem_bus_pkg bus/slot_bus_pkg cart_bus/dma_bus_pkg \
          $(addprefix cpu/p65c816/,P65816_pkg BCDAdder AddSubBCD ALU AddrGen MCode P65C816)) \
        rtl/common/dpram.vhd $(call quartus,memory/spram scpu128/scpu128_core)
BRIDGE := $(CORE) $(call quartus,scpu128/scpu128_bridge)

$(B)/quartus/%.vhd: $(Q)/%.vhd tools/quartus_compat.py
	mkdir -p $(@D)
	python3 tools/quartus_compat.py $< > $@.tmp && mv $@.tmp $@

# --- The firmware: ../firmware/scpu128 with this board's start-up code.
R  := riscv64-unknown-elf-
FW := /repo/firmware
FWSRC := scpu/fw/start.S scpu/fw/platform.c $(FW)/scpu128/main.c $(FW)/scpu128/host_runner.c
CFLAGS := -march=rv32i -mabi=ilp32 -Os -Wall -Wextra -ffreestanding -fno-builtin -nostdlib -static \
          -fno-delete-null-pointer-checks -msmall-data-limit=0 -DMMU_STALL_CLOCKS=19u -I$(FW)
firmware: $(B)/fw_image_pkg.vhd
$(B)/fw.elf: $(FWSRC) scpu/fw/link.ld $(wildcard $(FW)/scpu128/*.h) $(FW)/common/scpu_hw.h
	mkdir -p $(B)
	$(R)gcc $(CFLAGS) -T scpu/fw/link.ld -o $@ $(FWSRC) -lgcc
	$(R)size $@
$(B)/fw_image_pkg.vhd: $(B)/fw.elf scpu/fw/image.py
	$(R)objcopy -O binary $< $(B)/fw.bin
	python3 scpu/fw/image.py $(B)/fw.bin > $@

# --- The whole design. Upstream files as in memtest/build.mk.
UP     := rtl/upstream
up     = $(patsubst %,$(UP)/%.vhd,$(1))
compat = $(patsubst %,$(B)/compat/%.vhd,$(1))
$(B)/compat/%.vhd: $(UP)/%.vhd tools/ghdl_compat.py
	mkdir -p $(@D)
	python3 tools/ghdl_compat.py $< > $@.tmp && mv $@.tmp $@
RISCV := $(call up,alu_pkg core_pkg level_synchronizer pulse_synchronizer synchronizer_gzw sync_fifo \
           mem_bus_arbiter_pri_32 io_bus_bridge2 dsram gprf alu_logical alu_branch multiply csr) \
         $(call compat,decode_comb) $(call up,decode) $(call compat,fetch execute) $(call up,writeback core)
DDR   := rtl/common/pll1.vhd rtl/common/mem_sync.vhd $(call up,half_cycle_delay) \
         $(call compat,ddr2_ctrl_logic) rtl/common/mem_io.vhd rtl/common/read_watch.vhd \
         $(addprefix rtl/common/,ddr2_ctrl.vhd memreq_halfrate2.vhd) $(call up,startup)
BUS   := $(call quartus,$(addprefix cart_bus/,slot_timing slot_master_v4 c64_write_handoff dma_refresh_gen \
           dma_refresh_interlock refresh_reservation_control) scpu128/jiffy_timing_guard scpu128/scpu128_fw_bridge)
SYSTEM := $(BRIDGE) $(RISCV) $(BUS) $(B)/fw_image_pkg.vhd scpu/request_once.vhd scpu/jtag_port.vhd \
          scpu/pin_mux.vhd \
          scpu/fw_cpu.vhd scpu/scpu_system.vhd
DESIGN := $(SYSTEM) $(DDR) scpu/u2pl_scpu_top.vhd

$(B)/scpu.v: $(DESIGN) rtl/common/ecp5u_components.vhd tools/name_registers.py
	mkdir -p $(B)/top
	ghdl -a --std=08 --workdir=$(B)/top --work=ECP5U rtl/common/ecp5u_components.vhd
	ghdl -a $(GHDL) --workdir=$(B)/top -P$(B)/top $(DESIGN)
	ghdl --synth $(GHDL) --workdir=$(B)/top -P$(B)/top -Wno-binding --out=verilog u2pl_scpu_top > $(B)/top/ghdl.v
	python3 tools/name_registers.py $(B)/top/ghdl.v > $@

$(B)/whole.json: $(B)/scpu.v
	yosys -q -l $(B)/yosys.log -p "read_verilog $<; setattr -unset ramstyle -unset ram_style -unset syn_ramstyle a:*; \
	    synth_ecp5 -top u2pl_scpu_top -json $@; stat"

$(B)/split.json: $(B)/whole.json scpu/timing_rules.py tools/split_clock.py
	! grep ' Latch inferred' $(B)/yosys.log
	python3 tools/split_clock.py $< $(B)/scpu.v scpu/timing_rules.py sys_clock cpu_clock > $@.tmp && mv $@.tmp $@

$(B)/scpu.lpf: probe/u2pl_probe.lpf memtest/sdram.lpf scpu/scpu.lpf
	cat $^ > $@

$(B)/place%.txt: $(B)/split.json $(B)/scpu.lpf tools/check_timing.py tools/place_pins.py scpu/timing_rules.py
	PINS_LPF=$(B)/scpu.lpf PINS_COUNT=27 nextpnr-ecp5 --pre-place tools/place_pins.py --25k --package CABGA256 --speed 6 --seed $* --json $< --lpf $(B)/scpu.lpf \
	    --placer-heap-timingweight 30 --timing-allow-fail --textcfg $(B)/place$*.config --sdf $(B)/place$*.sdf -l $(B)/nextpnr$*.log -q
	python3 tools/check_timing.py $(B)/place$*.sdf $< $(B)/scpu.v scpu/timing_rules.py > $@.tmp; \
	    grep -q 'everything else' $@.tmp && mv $@.tmp $@

place: $(SEEDS:%=$(B)/place%.txt)
	@grep -H 'everything else: ' $^ | sed 's/.*place/seed /; s/.txt:/: /'

# The image: the seed with the most time to spare among those that pass every
# check, and only if the bitstream drives no other pins than it should.
image: $(B)/drivers.txt
$(B)/scpu.config: $(SEEDS:%=$(B)/place%.txt)
	s=$$(for t in $$(grep -L '^FAIL' $^); do \
	    echo "$$(sed -n 's/^ok   everything else: .*slack //p' $$t) $$t"; done | sort -rn | sed -n '1s/.* //p'); \
	    [ -n "$$s" ] || { echo "no seed meets the timing"; exit 1; }; \
	    echo "using $$s"; cp $${s%.txt}.config $@; cp $$s $(B)/timing.txt
$(B)/scpu.bit: $(B)/scpu.config
	ecppack --idcode 0x41111043 $< $@
$(B)/drivers.txt: $(B)/scpu.bit tools/check_drivers.py memtest/drivers.txt scpu/drivers.txt
	ecpunpack $< $(B)/unpacked.config
	cat memtest/drivers.txt scpu/drivers.txt > $(B)/allowed.txt
	python3 tools/check_drivers.py $(B)/unpacked.config $(B)/scpu.config $(B)/scpu.lpf \
	    $(B)/allowed.txt > $@.tmp; r=$$?; cat $@.tmp; [ $$r = 0 ] && mv $@.tmp $@

# --- Does the core meet 50 MHz? It is placed on its own with several seeds.
# nextpnr's results vary by about 1 ns with the seed, so one good one will do;
# an image must pass the same check with the seed it is built with.
T     := $(B)/trial
RULES := scpu/timing_rules.py
trial: $(SEEDS:%=$(T)/timing%.txt)
	@grep -H 'everything else: ' $^ | sed 's/.*timing/seed /; s/.txt:/: /'
	@grep -L '^FAIL' $^ | grep -q . || { echo "no seed meets the timing"; exit 1; }

$(T)/trial.v: $(BRIDGE) tools/name_registers.py scpu/trial/shell.py
	mkdir -p $(T)
	ghdl -a $(GHDL) --workdir=$(T) $(BRIDGE)
	ghdl --synth $(GHDL) --workdir=$(T) --out=verilog -gg_clock_hz=50000000 \
	    -gg_register_access=true scpu128_bridge > $(T)/ghdl.v
	python3 tools/name_registers.py $(T)/ghdl.v > $(T)/named.v
	python3 scpu/trial/shell.py $(T)/named.v scpu128_bridge > $(T)/shell.v
	cat $(T)/named.v $(T)/shell.v > $@

$(T)/trial.json: $(T)/trial.v $(RULES) tools/split_clock.py tools/registers.py
	yosys -q -l $(T)/yosys.log -p "read_verilog $<; \
	    setattr -unset ramstyle -unset ram_style -unset syn_ramstyle a:*; synth_ecp5 -top shell -json $(T)/whole.json"
	! grep ' Latch inferred' $(T)/yosys.log
	python3 tools/split_clock.py $(T)/whole.json $< $(RULES) clock cpu_clock > $@.tmp && mv $@.tmp $@

$(T)/timing%.txt: $(T)/trial.json scpu/trial/trial.lpf tools/check_timing.py
	nextpnr-ecp5 --25k --package CABGA256 --speed 6 --seed $* --json $< --lpf scpu/trial/trial.lpf \
	    --lpf-allow-unconstrained --placer-heap-timingweight 30 --timing-allow-fail --sdf $(T)/$*.sdf -l $(T)/nextpnr$*.log -q
	python3 tools/check_timing.py $(T)/$*.sdf $< $(T)/trial.v $(RULES) > $@.tmp; \
	    grep -q 'everything else:' $@.tmp && mv $@.tmp $@

# --- Does registering the access change what the core does? Random programs run
# on two cores, with and without it: seed, C64 mode, turbo, bytes, MMU writes.
S    := $(B)/sim
RUNS := 1-0-1-7600-mmu 2-0-1-7600-mmu 3-0-1-7600-mmu 4-1-1-7600 5-1-1-7600 6-0-0-900-mmu 7-1-0-900
sim: $(RUNS:%=$(S)/run-%)

$(S)/tb: $(CORE) scpu/request_once.vhd scpu/sim/tb_register_access.vhd
	mkdir -p $(S)
	ghdl -a $(GHDL) -O2 --workdir=$(S) $^
	ghdl -e $(GHDL) -O2 --workdir=$(S) -o $@ tb_register_access

field = $(word $(1),$(subst -, ,$(2)))
$(S)/run-%: $(S)/tb scpu/sim/random_program.py
	python3 scpu/sim/random_program.py $(call field,1,$*) $(call field,4,$*) $(call field,5,$*) > $(S)/$*.hex
	$(S)/tb -gg_program=$(S)/$*.hex "-gg_c64='$(call field,2,$*)'" "-gg_turbo='$(call field,3,$*)'" \
	    --max-stack-alloc=0 --ieee-asserts=disable > $(S)/$*.log 2>&1; \
	    sed -n 's/.*tb_register_access PASS/$*: PASS/p; s/.*failure): /$*: FAIL /p' $(S)/$*.log
	grep -q PASS $(S)/$*.log && touch $@

# --- The system with its firmware, next to a model of the C128.
Y := $(B)/system
$(Y)/tb: $(SYSTEM) sim/jtagg_model.vhd sim/lut4_model.vhd scpu/sim/tb_scpu_system.vhd
	mkdir -p $(Y)
	ghdl -a $(GHDL) -O2 --workdir=$(Y) $^
	ghdl -e $(GHDL) -O2 --workdir=$(Y) -o $@ tb_scpu_system
system-sim: $(Y)/tb
	$< --max-stack-alloc=0 --ieee-asserts=disable --stop-time=400ms

# --- Do all replies from the DDR2 arrive, whatever the clocks and DATAVALID do?
REPLIES := 0/0 450/0 -450/0 1500/0 -1500/0 0/7 450/5
L := $(B)/replies
$(L)/%.vhd: sim/clock_to_out.py
	mkdir -p $(L)
	python3 $< $(filter %/$*.vhd,$^) > $@
$(L)/pulse_synchronizer.vhd: rtl/upstream/pulse_synchronizer.vhd
$(L)/memreq_halfrate2.vhd: rtl/common/memreq_halfrate2.vhd
$(L)/read_watch.vhd: rtl/common/read_watch.vhd
$(L)/tb: $(call quartus,bus/mem_bus_pkg) $(addprefix $(L)/,pulse_synchronizer.vhd memreq_halfrate2.vhd read_watch.vhd) \
         sim/tb_replies.vhd
	ghdl -a $(GHDL) --workdir=$(L) $^
	ghdl -e $(GHDL) --workdir=$(L) -o $@ tb_replies
replies-sim: $(L)/tb
	for r in $(REPLIES); do for o in 0 1; do $< -gg_skew_ps=$${r%/*} -gg_drop=$${r#*/} -gg_odd=$$o \
	    --ieee-asserts=disable --stop-time=200us | grep PASS || exit 1; done; done

# --- Is 1 MHz exactly 1 MHz? Metal Dust's raster search on the whole design.
Z := $(B)/raster
$(Z)/fw.elf: scpu/fw/start.S scpu/sim/raster_fw.c scpu/fw/link.ld
	mkdir -p $(Z)
	$(R)gcc $(CFLAGS) -T scpu/fw/link.ld -o $@ $(filter-out %.ld,$^) -lgcc
$(Z)/fw_image_pkg.vhd: $(Z)/fw.elf scpu/fw/image.py
	$(R)objcopy -O binary $< $(Z)/fw.bin
	python3 scpu/fw/image.py $(Z)/fw.bin > $@
$(Z)/tb: $(BRIDGE) $(RISCV) $(BUS) $(Z)/fw_image_pkg.vhd $(filter scpu/%,$(SYSTEM)) sim/jtagg_model.vhd \
         sim/lut4_model.vhd scpu/sim/tb_raster_sync.vhd
	ghdl -a $(GHDL) -O2 --workdir=$(Z) $^
	ghdl -e $(GHDL) -O2 --workdir=$(Z) -o $@ tb_raster_sync
PHASES := 0 10
raster-sim: $(PHASES:%=$(Z)/run-%)
$(Z)/run-%: $(Z)/tb
	$< -gg_phase_ns=$* --max-stack-alloc=0 --ieee-asserts=disable > $(Z)/$*.log 2>&1; tail -4 $(Z)/$*.log
	grep -q PASS $(Z)/$*.log

.PHONY: raster-sim replies-sim firmware image place trial sim system-sim
.SECONDARY:
.DELETE_ON_ERROR:

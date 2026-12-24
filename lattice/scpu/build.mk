# Runs inside the container, from lattice/. The repository is mounted read-only
# at /repo for the sources that the Lattice build shares with the Cyclone one.
B    := build/scpu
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

# --- Does the core meet 50 MHz? It is placed on its own with several seeds.
# nextpnr's results vary by about 1 ns with the seed, so one good one will do;
# an image must pass the same check with the seed it is built with.
T     := $(B)/trial
SEEDS := 1 2 3 4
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
	    setattr -unset ramstyle -unset ram_style a:*; synth_ecp5 -top shell -json $(T)/whole.json"
	python3 tools/split_clock.py $(T)/whole.json $< $(RULES) clock cpu_clock > $@.tmp && mv $@.tmp $@

$(T)/timing%.txt: $(T)/trial.json scpu/trial/trial.lpf tools/check_timing.py
	nextpnr-ecp5 --25k --package CABGA256 --speed 6 --seed $* --json $< --lpf scpu/trial/trial.lpf \
	    --lpf-allow-unconstrained --timing-allow-fail --sdf $(T)/$*.sdf -l $(T)/nextpnr$*.log -q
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

.PHONY: trial sim
.SECONDARY:
.DELETE_ON_ERROR:

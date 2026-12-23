QSYS_SCRIPT ?= C:/intelFPGA_lite/18.1/quartus/sopc_builder/bin/qsys-script.exe
QSYS_GENERATE ?= C:/intelFPGA_lite/18.1/quartus/sopc_builder/bin/qsys-generate.exe
QUARTUS_SH ?= C:/intelFPGA_lite/18.1/quartus/bin64/quartus_sh.exe
VSIM ?= C:/intelFPGA_lite/18.1/modelsim_ase/win32aloem/vsim.exe
QSYS_TEMP := $(abspath .qsys_tmp)
QSYS_GENERATION_ID := 1790463914
QSYS_ID_PIN := scripts/pin_qsys_generation_id.sh

.PHONY: all scpu128 nios bake loader-hex sim clean

all: scpu128

# boot_memory is the Nios reset slave, so the loader HEX MUST be baked into it before the
# bitstream is assembled -- `bake` depends on `nios` (qsys-generate regenerates the all-zero
# placeholder) and on the freshly built loader HEX, and runs before compile so no bitstream
# can reset into blank RAM.
scpu128: bake
	"$(QUARTUS_SH)" --flow compile ultimate-scpu128

nios: nios/ultimate_scpu_nios/synthesis/ultimate_scpu_nios.qip

LOADER_DIR   := ../firmware/loader
LOADER_HEX   := $(LOADER_DIR)/result/scpu128-loader.hex
BOOT_MEM_HEX := nios/ultimate_scpu_nios/synthesis/submodules/ultimate_scpu_nios_boot_memory.hex

loader-hex:
	$(MAKE) -C $(LOADER_DIR) loader

bake: nios loader-hex
	cp -f "$(LOADER_HEX)" "$(BOOT_MEM_HEX)"

# --search-path picks up the custom flash_spi component (ip/flash_spi/flash_spi_hw.tcl);
# a bare "$" element appends Qsys's default search path.
nios/ultimate_scpu_nios.qsys: nios/create_nios.tcl nios/ip/flash_spi/flash_spi_hw.tcl nios/ip/flash_spi/flash_spi.vhd
	cd nios && "$(QSYS_SCRIPT)" --search-path="ip,$$" --script=create_nios.tcl

nios/ultimate_scpu_nios/synthesis/ultimate_scpu_nios.qip: nios/ultimate_scpu_nios.qsys $(QSYS_ID_PIN)
	mkdir -p "$(QSYS_TEMP)"
	TEMP="$(QSYS_TEMP)" TMP="$(QSYS_TEMP)" "$(QSYS_GENERATE)" nios/ultimate_scpu_nios.qsys --search-path="nios/ip,$$" --synthesis=VHDL
	# Qsys derives this ID from the wall clock. It changes synthesized logic and
	# can therefore perturb a timing-sensitive fit even when source is unchanged.
	bash "$(QSYS_ID_PIN)" "$(QSYS_GENERATION_ID)" nios/ultimate_scpu_nios/synthesis

# Pick a testbench with SIM_DO=<script>.do; see sim/ for the rest.
SIM_DO ?= run_scpu128_min_mem.do

sim:
	cd ../sim && "$(VSIM)" -do $(SIM_DO)

clean:
	rm -rf .qsys_tmp db incremental_db output_files nios/ultimate_scpu_nios

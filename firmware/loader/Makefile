# SCPU128 persistent-flash boot loader.
#
#   make check   host build + run the loader unit test (native gcc), then the
#                manifest suite it depends on
#   make loader  build the Nios boot-RAM loader ELF + the mem-init HEX (nios2-elf)
#   make all     both
#
# The loader control flow (loader.c) is shared: `check` links it against the mock HAL
# (hal_mock.c) on the host; `loader` links it against the Nios HAL (hal_nios.c) + the
# boot-RAM linker script. u2p_manifest.{c,h} come from ../persist.

# ---- host test (portable: PowerShell/MinGW + POSIX) --------------------------
ifeq ($(origin CC),default)
CC := gcc
endif
CFLAGS  ?= -std=c99 -Wall -Wextra -O2
PERSIST := ../persist

ifeq ($(OS),Windows_NT)
EXE := .exe
RUN :=
RMF  = cmd /c del /q
else
EXE :=
RUN := ./
RMF  = rm -f
endif

# ---- Nios loader (bare-metal nios2-elf) --------------------------------------
NIOS2_PREFIX  ?= C:/intelFPGA_lite/18.1/nios2eds/bin/gnu/H-x86_64-mingw32/bin/nios2-elf
NIOS2EDS_BIN  ?= C:/intelFPGA_lite/18.1/nios2eds/bin
NCC     := $(NIOS2_PREFIX)-gcc.exe
NOBJCPY := $(NIOS2_PREFIX)-objcopy.exe
NSIZE   := $(NIOS2_PREFIX)-size.exe
ELF2HEX := $(NIOS2EDS_BIN)/elf2hex.exe

RESULT  := result
ELF     := $(RESULT)/scpu128-loader.elf

NCFLAGS := -Os -Wall -Wextra -ffreestanding -fno-builtin -mno-hw-div -mno-hw-mul -G0 -I$(PERSIST)
# -nostdlib drops libc/CRT (bare metal); -lgcc restores only the compiler helper routines
# (e.g. __mulsi3 -- the Nios II/e "Tiny" core has no hardware multiplier).
NLDFLAGS := -nostdlib -T loader_boot.ld -Wl,-Map,$(RESULT)/scpu128-loader.map
NLDLIBS  := -lgcc
# Boot RAM = 8 KiB at 0x00020000 (see create_nios.tcl boot_memory), 32-bit words.
BOOT_BASE := 0x00020000
BOOT_END  := 0x00021fff
HEX     := $(RESULT)/scpu128-loader.hex

.PHONY: all check loader clean

all: check loader

# `check` runs the loader flow test, the DDR calibration test, AND the shared manifest
# suite (structural validation lives there) so the one command actually executes them all.
check: test_loader$(EXE) test_ddr$(EXE)
	$(RUN)test_loader$(EXE)
	$(RUN)test_ddr$(EXE)
	$(MAKE) -C $(PERSIST) check

test_loader$(EXE): loader.c hal_mock.c test_loader.c $(PERSIST)/u2p_manifest.c \
                   loader.h hal.h hal_mock.h $(PERSIST)/u2p_manifest.h
	$(CC) $(CFLAGS) -I$(PERSIST) loader.c hal_mock.c test_loader.c $(PERSIST)/u2p_manifest.c -o $@

test_ddr$(EXE): ddr_cal.c ddr_hal_mock.c test_ddr.c ddr_hal.h ddr_hal_mock.h
	$(CC) $(CFLAGS) ddr_cal.c ddr_hal_mock.c test_ddr.c -o $@

$(RESULT):
	mkdir -p $@

loader: $(HEX)

$(ELF): loader_start.S loader.c hal_nios.c ddr_cal.c nios_main.c libc_stubs.c \
        $(PERSIST)/u2p_manifest.c loader.h hal.h ddr_hal.h loader_boot.ld \
        $(PERSIST)/u2p_manifest.h | $(RESULT)
	$(NCC) $(NCFLAGS) $(NLDFLAGS) loader_start.S loader.c hal_nios.c ddr_cal.c nios_main.c \
	    libc_stubs.c $(PERSIST)/u2p_manifest.c $(NLDLIBS) -o $@
	$(NSIZE) $@

# elf2hex emits the Quartus onchip-memory init HEX (width-32, word-addressed) for the
# 8 KiB boot span; the result overwrites the boot_memory placeholder at bake time.
$(HEX): $(ELF)
	$(ELF2HEX) --input=$(ELF) --output=$@ --base=$(BOOT_BASE) --end=$(BOOT_END) --width=32 --record=4

clean:
	-$(RMF) test_loader$(EXE) test_ddr$(EXE)
	-rm -rf $(RESULT)

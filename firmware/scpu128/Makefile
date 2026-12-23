NIOS2_PREFIX ?= C:/intelFPGA_lite/18.1/nios2eds/bin/gnu/H-x86_64-mingw32/bin/nios2-elf
CC := $(NIOS2_PREFIX)-gcc.exe
OBJCOPY := $(NIOS2_PREFIX)-objcopy.exe
SIZE := $(NIOS2_PREFIX)-size.exe

SCPU_ROM ?= D:/Development/Repos/1541ultimate/roms/supercpu.dos.2.04.bin
RESULT := result
TARGET := $(RESULT)/ultimate-scpu128-firmware.elf
ROMOBJ := $(RESULT)/supercpu_rom.o

CFLAGS := -Os -Wall -Wextra -ffreestanding -fno-builtin -mno-hw-div -mno-hw-mul -G 0 $(EXTRA_CFLAGS)
LDFLAGS := -nostdlib -T ../common/linker.ld

.PHONY: all clean

all: $(TARGET)

$(RESULT):
	mkdir -p $@

$(ROMOBJ): $(SCPU_ROM) | $(RESULT)
	$(OBJCOPY) -I binary -O elf32-littlenios2 -B nios2 \
	    --rename-section .data=.scpu_rom,alloc,load,readonly,data,contents \
	    $< $@

$(TARGET): ../common/start.S main.c host_runner.c host_runner.h cold_patch.h ../common/scpu_hw.h ../common/linker.ld $(ROMOBJ) | $(RESULT)
	$(CC) $(CFLAGS) $(LDFLAGS) ../common/start.S main.c host_runner.c $(ROMOBJ) -o $@
	$(SIZE) $@

clean:
	rm -rf $(RESULT)

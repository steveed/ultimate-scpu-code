NIOS2_PREFIX ?= C:/intelFPGA_lite/18.1/nios2eds/bin/gnu/H-x86_64-mingw32/bin/nios2-elf
CC := $(NIOS2_PREFIX)-gcc.exe
SIZE := $(NIOS2_PREFIX)-size.exe

RESULT := result
TARGET := $(RESULT)/ultimate-scpu128-boot.elf

CFLAGS := -Os -Wall -Wextra -ffreestanding -fno-builtin -mno-hw-div -mno-hw-mul -G0
LDFLAGS := -nostdlib -T ../common/linker.ld

.PHONY: all clean

all: $(TARGET)

$(RESULT):
	mkdir -p $@

$(TARGET): ../common/start.S main.c ../common/scpu_hw.h ../common/linker.ld | $(RESULT)
	$(CC) $(CFLAGS) $(LDFLAGS) ../common/start.S main.c -o $@
	$(SIZE) $@

clean:
	rm -rf $(RESULT)

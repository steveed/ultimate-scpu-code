# Host tools + tests for the SCPU128 persistent-flash APPL manifest (Stage A, offline).
# HOST programs (native gcc), not Nios firmware. u2p_manifest.{h,c} is the shared
# format + validator the on-FPGA loader also compiles.
#
#   make check    build + run the unit test AND the process-level tool test
#   make all      build pack_app + verify_app + test_manifest
#
# Portable across the Quartus/MinGW PowerShell shell and POSIX (Git Bash/Linux):
#   from PowerShell:  mingw32-make clean all check
#   from a POSIX sh:  make clean all check
#
# GNU make's built-in default is CC=cc; override only that default so an explicit
# environment/command-line CC still wins.
ifeq ($(origin CC),default)
CC := gcc
endif
CFLAGS ?= -std=c99 -Wall -Wextra -O2
PYTHON ?= python

ifeq ($(OS),Windows_NT)
EXE := .exe
RUN :=
RMF  = cmd /c del /q
RMRF = cmd /c rmdir /s /q
else
EXE :=
RUN := ./
RMF  = rm -f
RMRF = rm -rf
endif

all: pack_app$(EXE) verify_app$(EXE) test_manifest$(EXE) test_preflight$(EXE) test_rom_patch$(EXE)

pack_app$(EXE): u2p_manifest.c pack_app.c u2p_manifest.h
	$(CC) $(CFLAGS) u2p_manifest.c pack_app.c -o $@

verify_app$(EXE): u2p_manifest.c verify_app.c u2p_manifest.h
	$(CC) $(CFLAGS) u2p_manifest.c verify_app.c -o $@

test_manifest$(EXE): u2p_manifest.c test_manifest.c u2p_manifest.h
	$(CC) $(CFLAGS) u2p_manifest.c test_manifest.c -o $@

test_preflight$(EXE): u2p_manifest.c updater/preflight.c updater/test_preflight.c updater/preflight.h u2p_manifest.h
	$(CC) $(CFLAGS) u2p_manifest.c updater/preflight.c updater/test_preflight.c -o $@

test_rom_patch$(EXE): updater/rom_patch.c updater/test_rom_patch.c updater/rom_patch.h
	$(CC) $(CFLAGS) updater/rom_patch.c updater/test_rom_patch.c -o $@

check: test_manifest$(EXE) test_preflight$(EXE) test_rom_patch$(EXE) pack_app$(EXE) verify_app$(EXE)
	$(RUN)test_manifest$(EXE)
	$(RUN)test_preflight$(EXE)
	$(RUN)test_rom_patch$(EXE)
	$(PYTHON) test_tools.py

clean:
	-$(RMF) pack_app$(EXE) verify_app$(EXE) test_manifest$(EXE) test_preflight$(EXE) test_rom_patch$(EXE)

.PHONY: all check clean

/*
 * loader_start.S -- Nios II reset/startup for the boot-RAM loader. Placed in .reset so
 * the linker keeps it first; once boot_memory becomes the reset slave (offset 0), the
 * Nios resets straight into _start here. Sets the stack to the top of boot RAM, zeroes
 * .bss, and enters loader_main (which never returns: it jumps to the runtime on success
 * or blinks a bounded LED code on failure).
 */
.section .reset, "ax"
.global _start
.extern loader_main
.extern __bss_start
.extern __bss_end
.extern __stack_top

_start:
    wrctl status, zero        /* status.PIE = 0: interrupts disabled explicitly */
    wrctl ienable, zero       /* mask every IRQ source (no exception slave use)  */
    movia sp, __stack_top
    movia r2, __bss_start
    movia r3, __bss_end

1:
    bgeu r2, r3, 2f
    stw zero, 0(r2)
    addi r2, r2, 4
    br 1b

2:
    call loader_main

3:
    br 3b

.section .reset, "ax"
.global _start
.extern main
.extern __bss_start
.extern __bss_end
.extern __stack_top

_start:
    movia sp, __stack_top
    movia r2, __bss_start
    movia r3, __bss_end

1:
    bgeu r2, r3, 2f
    stw zero, 0(r2)
    addi r2, r2, 4
    br 1b

2:
    call main

3:
    br 3b

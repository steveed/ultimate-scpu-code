/*
 * loader_boot.ld -- links the SCPU128 boot loader ENTIRELY inside the 8 KiB Nios boot
 * RAM (boot_memory @0x00020000; see create_nios.tcl). text/rodata/rwdata/bss AND the
 * downward-growing stack all live here, so the loader never touches the on-chip runtime
 * RAM at 0 that it overwrites. A reserved stack window plus a hard ASSERT make the build
 * FAIL if the static footprint would not leave room for the stack.
 */
ENTRY(_start)

/* Keep in sync with create_nios.tcl boot_memory (base 0x00020000, size 8192). */
__boot_origin = 0x00020000;
__boot_length = 8192;
__stack_reserve = 0x400;   /* 1 KiB reserved for the loader's call stack */

MEMORY
{
    bootram (rwx) : ORIGIN = 0x00020000, LENGTH = 8K
}

SECTIONS
{
    .text :
    {
        KEEP(*(.reset))
        *(.text)
        *(.text.*)
        *(.rodata)
        *(.rodata.*)
    } > bootram

    .rwdata :
    {
        *(.rwdata)
        *(.rwdata.*)
        *(.data)
        *(.data.*)
    } > bootram

    .bss (NOLOAD) :
    {
        . = ALIGN(4);
        __bss_start = .;
        *(.bss)
        *(.bss.*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > bootram

    __stack_top = __boot_origin + __boot_length;   /* stack grows down from 0x00022000 */

    /* Build-time overflow guard: static image + reserved stack must fit the boot RAM. */
    ASSERT(__bss_end <= (__boot_origin + __boot_length - __stack_reserve),
        "loader overflows boot RAM: text+rodata+data+bss + 1KiB stack exceeds 0x20000..0x21fff")
}

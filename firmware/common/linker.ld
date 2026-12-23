ENTRY(_start)

MEMORY
{
    onchip  (rwx) : ORIGIN = 0x00000000, LENGTH = 32K
    scpurom (r)   : ORIGIN = 0x04F00000, LENGTH = 128K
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
    } > onchip

    .rwdata :
    {
        *(.rwdata)
        *(.rwdata.*)
        *(.data)
        *(.data.*)
    } > onchip

    .bss (NOLOAD) :
    {
        . = ALIGN(4);
        __bss_start = .;
        *(.bss)
        *(.bss.*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > onchip

    .scpu_rom 0x04F00000 :
    {
        KEEP(*(.scpu_rom))
    } > scpurom

    __stack_top = ORIGIN(onchip) + LENGTH(onchip);
}

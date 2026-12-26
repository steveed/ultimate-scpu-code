ENTRY(_start)
MEMORY { ram (rwx) : ORIGIN = 0, LENGTH = 32K }
SECTIONS {
    .text : { KEEP(*(.text.start)) *(.text*) *(.rodata*) *(.srodata*) . = ALIGN(4); } > ram
    .data : { *(.rwdata*) *(.data*) *(.sdata*) . = ALIGN(4); } > ram
    .bss (NOLOAD) : { __bss_start = .; *(.sbss*) *(.bss*) *(COMMON) . = ALIGN(4); __bss_end = .; } > ram
    __stack_top = ORIGIN(ram) + LENGTH(ram);
    ASSERT(__stack_top - __bss_end >= 2048, "no room for the stack")
}

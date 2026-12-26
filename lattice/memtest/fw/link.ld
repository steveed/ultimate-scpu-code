MEMORY { rom : ORIGIN = 0x80000000, LENGTH = 0xE00
         ram : ORIGIN = 0x80000E00, LENGTH = 0x200 }
ENTRY(_start)
SECTIONS {
    .text : { *(.text.start) *(.text*) *(.rodata*) *(.srodata*) . = ALIGN(4); } > rom
    .data : { *(.data*) *(.sdata*) } > ram
    ASSERT(SIZEOF(.data) == 0, "initialised data is not copied at start-up")
    .bss (NOLOAD) : { __bss_start = .; *(.sbss*) *(.bss*) *(COMMON) . = ALIGN(4); __bss_end = .; } > ram
    __stack_top = ORIGIN(ram) + LENGTH(ram);
    ASSERT(__stack_top - __bss_end >= 256, "no room for the stack")
}

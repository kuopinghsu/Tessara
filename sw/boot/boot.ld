/* The boot memory lies directly above 4 GiB of DDR4, see rtl/ts_pkg.sv */
ENTRY(_start)
MEMORY { boot (rwx) : ORIGIN = 0x180000000, LENGTH = 64K }
SECTIONS {
  .text   : { *(.text.start) *(.text .text.*) } > boot
  .rodata : { *(.rodata .rodata.* .srodata .srodata.*) } > boot
  .data   : { . = ALIGN(16); *(.data .data.*) __global_pointer$ = . + 0x800; *(.sdata .sdata.*) . = ALIGN(16); } > boot
  .bss    : { _bss = .; *(.sbss .sbss.* .bss .bss.* COMMON) . = ALIGN(16); _bss_end = .; } > boot
  _stack = ORIGIN(boot) + LENGTH(boot);
  /DISCARD/ : { *(.comment) *(.note .note.*) *(.eh_frame*) *(.riscv.attributes) }
}
ASSERT(_stack - _bss_end >= 8192, "no room for the stack")

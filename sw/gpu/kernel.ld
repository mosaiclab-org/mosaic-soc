/* A kernel image at address 0, with the stacks below 32 KiB. */
ENTRY(_start)
SECTIONS {
  . = 0;
  .text : { *(.text.start) *(.text*) *(.rodata*) *(.srodata*) }
  .data : { *(.data*) *(.sdata*) *(.bss*) *(.sbss*) *(COMMON) }
  _stack_top = 0x8000;
  ASSERT(. <= 0x7000, "the kernel image runs into the stacks")
  /DISCARD/ : { *(.comment) *(.riscv.attributes) *(.eh_frame*) *(.note*) }
}

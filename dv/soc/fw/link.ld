OUTPUT_ARCH(riscv)
ENTRY(_start)
SECTIONS {
  . = 0x00000000;
  .text : { *(.text.init) *(.text*) *(.rodata*) }
  ASSERT(SIZEOF(.text) <= 65536, "boot ROM overflow")
}

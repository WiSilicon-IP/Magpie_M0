OUTPUT_ARCH(riscv)
ENTRY(_start)
/* Boot ROM 0x0000_0000–0x0000_FFFF。最後 256 B 保留給 Smrnmi 向量（magpie_m0_top 的 RNMI_VEC／RNMI_EXC_VEC）：
   .rnmi_vec 0x0000_FF00（RNMI 中斷）、.rnmi_exc_vec 0x0000_FF80（mnstatus.NMIE=0 期間的例外）。 */
SECTIONS {
  . = 0x00000000;
  .text : { *(.text.init) *(.text*) *(.rodata*) }
  ASSERT(SIZEOF(.text) <= 0xFF00, "boot ROM code overlaps the RNMI vectors at 0xFF00")
  .rnmi_vec 0x0000FF00 : { KEEP(*(.rnmi_vec)) }
  ASSERT(SIZEOF(.rnmi_vec) <= 0x80, "RNMI handler exceeds 0xFF00-0xFF7F")
  .rnmi_exc_vec 0x0000FF80 : { KEEP(*(.rnmi_exc_vec)) }
  ASSERT(SIZEOF(.rnmi_exc_vec) <= 0x80, "RNMI exception handler exceeds 0xFF80-0xFFFF")
}

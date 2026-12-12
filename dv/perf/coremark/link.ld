/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright (c) 2026 WiSilicon. All rights reserved. */
/* Magpie_M0 CoreMark：Boot ROM 64 KiB @ 0x0（程式、唯讀資料、.data 初值），SRAM 64 KiB @ 0x8000_0000 */
OUTPUT_ARCH(riscv)
ENTRY(_start)
MEMORY {
  ROM (rx)  : ORIGIN = 0x00000000, LENGTH = 64K
  RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 64K - 16
}
SECTIONS {
  .text : { *(.text.init) *(.text*) *(.rodata*) *(.srodata*) . = ALIGN(4); } > ROM
  .data : { __data_start = .; *(.data*) *(.sdata*) . = ALIGN(4); __data_end = .; } > RAM AT > ROM
  __data_load = LOADADDR(.data);
  .bss (NOLOAD) : { __bss_start = .; *(.bss*) *(.sbss*) *(COMMON) . = ALIGN(4); __bss_end = .; } > RAM
  __global_pointer$ = __data_start + 0x800;
  __stack_top = ORIGIN(RAM) + LENGTH(RAM);
}

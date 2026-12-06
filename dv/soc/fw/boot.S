.section .text.init
.globl _start
_start:
  la t0, trap
  csrw mtvec, t0
  # Smrnmi：reset 後 mnstatus.NMIE=0，此時所有中斷被遮罩、例外導向 RNMI_EXC_VEC；trap 設定完成後開啟
  csrsi 0x744, 8          # mnstatus.NMIE = 1
  li sp, 0x8000fff0
  li s8, 0

  li t0, 6
  li t1, 7
  mul t2, t0, t1
  c.addi t2, 1
  li t3, 43
  bne t2, t3, fail

  # Exercise both CPU ports against SRAM by executing a load/store loop there.
  la t0, sram_work
  la t1, sram_work_end
  li a0, 0x80000100
  mv t2, a0
copy_work:
  lw t3, 0(t0)
  sw t3, 0(t2)
  addi t0, t0, 4
  addi t2, t2, 4
  bne t0, t1, copy_work
  li a1, 0x80000040
  jalr a0
  lw t0, 0(a1)
  li t1, 32
  bne t0, t1, fail
  li t4, 0x80000000
  li t2, 43
  sw t2, 0(t4)
  li t5, 0xa5
  sb t5, 1(t4)
  lw t2, 0(t4)
  li t3, 0xa52b
  bne t2, t3, fail

  li t0, 0x10002000
  lw t1, 0(t0)
  li t2, 0xa5
  bne t1, t2, fail
#ifdef MAGPIE_FPGA
  li t1, 0x3ff
#else
  li t1, 0xff
#endif
  sw t1, 20(t0)
  li t1, 0x5a
  sw t1, 4(t0)
  lw t2, 4(t0)
  bne t1, t2, fail

  li t0, 0x10000000
#ifdef MAGPIE_FPGA
  li t1, 26 # 50 MHz / (16 * (26 + 1)) = 115741 baud
  sw t1, 16(t0)
#else
  sw zero, 16(t0)
#endif
  li t1, 13
  sw t1, 12(t0)
  li t1, 77
  sw t1, 0(t0)
  li t1, 48
  sw t1, 0(t0)
  li t1, 10
  sw t1, 0(t0)

  li s0, 0
  li s1, 1
  li s2, 5
  li s3, 0x40000000
  la s4, after_unmapped
  lw t0, 0(s3)
  j fail
after_unmapped:
  li s2, 5
  li s3, 0x10003000
  la s4, after_apb_hole
  lw t0, 0(s3)
  j fail
after_apb_hole:
  li s2, 5
  li s3, 0x10000020
  la s4, after_uart_error
  lw t0, 0(s3)
  j fail
after_uart_error:
  li s2, 7
  li s3, 0
  la s4, after_rom_write
  sw zero, 0(s3)
  j fail
after_rom_write:
  li s2, 1
  li s3, 0x10000000
  la s4, after_fetch
  jr s3
after_fetch:
  li t0, 5
  bne s0, t0, fail
  li s1, 0
  li s5, 0
  li t0, 0x80
  csrw mie, t0
  csrsi mstatus, 8
  li t0, 0x10001000
  li t1, 50
  sw t1, 0(t0)
  li t1, 11
  sw t1, 8(t0)
1:
  beqz s5, 1b

  # Exercise CLINT software IRQ and the MMIO timer through the AXI register bridge.
  li s7, 0
  li t0, 0x02000000
  lw t1, 0(t0)
  bnez t1, fail
  li t1, 8
  csrs mie, t1
  li t1, 1
  sb t1, 0(t0)
4:
  beqz s7, 4b
  lw t1, 0(t0)
  bnez t1, fail

  li t0, 0x0200bff8
  lw t1, 0(t0)
  lw t2, 0(t0)
  bgeu t1, t2, fail
  addi t2, t2, 80
  li t0, 0x02004000
  lw t1, 4(t0)
  li t3, -1
  bne t1, t3, fail
  sw t2, 0(t0)
  sw zero, 4(t0)
5:
  li t0, 2
  bne s5, t0, 5b

  # PLIC source 2 is GPIO. A matching threshold must mask it until lowered.
  li s6, 0
  li t0, 0x0c000000
  li t1, 1
  sw t1, 8(t0)
  li t0, 0x0c002000
  li t1, 4
  sw t1, 0(t0)
  li t0, 0x0c200000
  li t1, 1
  sw t1, 0(t0)
  li t0, 0x10002000
  li t1, 1
  sw t1, 32(t0)
  sw t1, 24(t0)
  li t0, 0x0c001000
  lw t1, 0(t0)
  andi t1, t1, 4
  beqz t1, fail
  csrr t1, mip
  li t2, 0x800
  and t1, t1, t2
  bnez t1, fail
  li t0, 0x800
  csrs mie, t0
  li t0, 0x0c200000
  sw zero, 0(t0)
3:
  beqz s6, 3b
  li t0, 0x0c001000
  lw t1, 0(t0)
  andi t1, t1, 4
  bnez t1, fail

  # Keep both IRQs pending while MIE is disabled, then test priority and re-pending.
  csrci mstatus, 8
  li s8, 1
  li s9, 0
  li s11, 0
  li t0, 0x0c000000
  li t1, 3
  sw t1, 4(t0)
  li t0, 0x0c002000
  li t1, 6
  sw t1, 0(t0)
  li t0, 0x10002000
  li t1, 1
  sw t1, 24(t0)
  li t0, 0x10000000
#ifdef MAGPIE_FPGA
wait_banner:
  lw t1, 8(t0)
  andi t1, t1, 16 # Wait until TX shifter and FIFO are both idle.
  bnez t1, wait_banner
  li t1, 143 # TX, RX, 8N1 and internal loopback.
#else
  li t1, 15
#endif
  sw t1, 12(t0)
  li t1, 2
  sw t1, 24(t0)
  li a2, 0x8000fff8
  sw s8, 0(a2)
#ifdef MAGPIE_FPGA
  jal send_loopback
#endif
  li t0, 0x0c001000
wait_both:
  lw t1, 0(t0)
  andi t1, t1, 6
  li t2, 6
  bne t1, t2, wait_both
  csrsi mstatus, 8
wait_contest:
  li t0, 3
  bne s9, t0, wait_contest
  li t0, 0x0c001000
  lw t1, 0(t0)
  bnez t1, fail

  # Phase 2/4 exercise SRAM load/store. Phase 3/5 exercise MUL and DIV.
  li s8, 2
latency_case:
  mv a3, s9
  sw s8, 0(a2)
#ifdef MAGPIE_FPGA
  jal send_loopback
#endif
  andi a4, s8, 1
  bnez a4, arithmetic_work
memory_work:
  lw a4, 0(a1)
  addi a4, a4, 1
  sw a4, 0(a1)
  beq s9, a3, memory_work
  j next_case
arithmetic_work:
  li a5, 7
  li a6, 19
1:
  mul a4, a5, a6
  div a4, a4, a5
  bne a4, a6, fail
  beq s9, a3, 1b
next_case:
  li t0, 0x0c001000
  lw t1, 0(t0)
  bnez t1, fail
  addi s8, s8, 1
  li t0, 6
  bne s8, t0, latency_case
  li t0, 7
  bne s9, t0, fail
#ifdef MAGPIE_DCLS
  jal dcls_check
#endif
#ifdef MAGPIE_FPGA
  la a0, board_pass
  li a1, 0x15a
  jal board_result
#endif
  li t0, 0x8000fffc
  li t1, 1
  sw t1, 0(t0)
2: j 2b

.balign 4
trap:
  csrr t0, mcause
  li t1, 0x80000007
  beq t0, t1, timer_irq
  li t1, 0x8000000b
  beq t0, t1, gpio_irq
  li t1, 0x80000003
  beq t0, t1, soft_irq
  beqz s1, fail
  bne t0, s2, fail
  csrr t1, mtval
  bne t1, s3, fail
  addi s0, s0, 1
  csrw mepc, s4
  mret
timer_irq:
  bnez s1, fail
  bnez s5, clint_timer_irq
  li t0, 0x10001000
  li t1, 1
  sw zero, 8(t0)
  sw t1, 12(t0)
  li s5, 1
  mret
clint_timer_irq:
  li t1, 1
  bne s5, t1, fail
  li t0, 0x02004000
  li t1, -1
  sw t1, 4(t0)
  li s5, 2
  mret
soft_irq:
  bnez s1, fail
  bnez s7, fail
  li t0, 0x02000000
  sw zero, 0(t0)
  li s7, 1
  mret
gpio_irq:
  bnez s8, external_irq
  bnez s1, fail
  li t0, 0x0c200004
  lw t1, 0(t0)
  li t2, 2
  bne t1, t2, fail
  lw t1, 0(t0)
  bnez t1, fail
  li t0, 0x10002000
  lw t1, 40(t0)
  andi t1, t1, 1
  beqz t1, fail
  sw zero, 24(t0)
  sw t1, 40(t0)
  li t0, 0x0c200004
  sw t2, 0(t0)
  li s6, 1
  mret
external_irq:
  li t0, 0x0c200004
  lw t1, 0(t0)
  li t2, 1
  beq s8, t2, contest_claim
  bne t1, t2, fail
  j uart_claim
contest_claim:
  beqz s9, first_claim
  li t2, 2
  bne t1, t2, fail
  bnez s11, clear_gpio
  # Complete while GPIO is still asserted. It must be claimed again.
  li s11, 1
  j complete_irq
clear_gpio:
  li t0, 0x10002000
  sw zero, 24(t0)
  li t2, 1
  sw t2, 40(t0)
  j complete_irq
first_claim:
  bne t1, t2, fail
uart_claim:
  li t0, 0x10000000
  lw t2, 4(t0)
  li t0, 0x96
  bne t2, t0, fail
complete_irq:
  li t0, 0x0c200004
  sw t1, 0(t0)
  addi s9, s9, 1
  mret
fail:
#ifdef MAGPIE_FPGA
  la a0, board_fail
  li a1, 0x25a
  jal board_result
#endif
  li t0, 0x8000fffc
  li t1, 2
  sw t1, 0(t0)
  j fail

#ifdef MAGPIE_FPGA
send_loopback:
  li t0, 0x10000000
  li t1, 0x96
  sw t1, 0(t0)
  ret

board_result:
  li t0, 0x10002000
  li t1, 0x3ff
  sw t1, 20(t0)
  sw a1, 4(t0)
  li t0, 0x10000000
  li t1, 26
  sw t1, 16(t0)
  li t1, 13 # Disable loopback before reporting.
  sw t1, 12(t0)
1:
  lbu t2, 0(a0)
  beqz t2, 3f
2:
  lw t1, 8(t0)
  andi t1, t1, 1
  bnez t1, 2b
  sw t2, 0(t0)
  addi a0, a0, 1
  j 1b
3:
  ret
board_pass:
#ifdef MAGPIE_DCLS
  .ascii "[magpie_m0] DCLS self-test OK, fault injection detected\r\n"
#endif
  .asciz "[magpie_m0] PASS\r\n"
board_fail:
  .asciz "[magpie_m0] FAIL\r\n"
#endif

#ifdef MAGPIE_DCLS
# DCLS 檢查（FPGA 頂層把 DCLS 接到 GPIO）：out[16] 自測、[17] 清除、[18] 故障注入；
# in[16] 告警 dcls_err、in[17] 自測通過 dcls_st_ok。
# 故障注入翻轉 shadow 下一次取指的 i_rdata[1]；本段以 norvc 編譯，被翻轉的一定是 32-bit 指令，
# shadow 的下一個 PC 必然與 main 不同，比較器必須告警。main 不受影響，韌體可繼續回報結果。
# 獨立 section：連結使用 --no-relax，同一 section 內的 .balign 不保證對齊；input section 的對齊則一定生效。
# 指令必須 4-byte 對齊，每次取指的字才剛好是一條完整的 32-bit 指令。
.section .text.dcls,"ax",@progbits
.option push
.option norvc
.balign 4
dcls_check:
  li t0, 0x10002000
  lw t1, 20(t0)
  li t2, 0x70000
  or t1, t1, t2
  sw t1, 20(t0)          # OE |= bit 16..18
  lw t1, 0(t0)
  srli t1, t1, 16
  andi t1, t1, 3
  bnez t1, fail          # 1) 無故障：不得已有告警，也尚未自測
  li t2, 0x10000
  sw t2, 8(t0)           # 2) 比較器自測：bit16 上升沿
  sw t2, 12(t0)
  li t3, 64
1:
  addi t3, t3, -1
  bnez t3, 1b
  lw t1, 0(t0)
  srli t1, t1, 16
  andi t1, t1, 3
  li t2, 2
  bne t1, t2, fail       #    st_ok=1，且自測造成的 1-cycle 告警已還原
  li t2, 0x40000
  sw t2, 8(t0)           # 3) 故障注入：bit18 上升沿
  sw t2, 12(t0)
  li t3, 64
2:
  addi t3, t3, -1
  bnez t3, 2b
  lw t1, 0(t0)
  srli t1, t1, 16
  andi t1, t1, 1
  beqz t1, fail          #    必須告警（latched）
  ret
.option pop
.text
#endif

.section .text.sram_work,"ax",@progbits
.option push
.option norvc
.balign 4
sram_work:
  sw zero, 0(a1)
  li a4, 32
1:
  lw a5, 0(a1)
  addi a5, a5, 1
  sw a5, 0(a1)
  bne a5, a4, 1b
  ret
sram_work_end:
.option pop

# Smrnmi 向量（link.ld 放在 Boot ROM 最後 256 B）。本測試不觸發 NMI：
#   RNMI（0xFF00）：保存 t0／t1 後把 SRAM 0x8000_FFF4 的 RNMI 計數加 1，mnret 回到 mnepc（最小版本：記錄後返回）
#   RNMI 例外（0xFF80）：NMIE=0 期間的例外不可回復，視為失敗
.section .rnmi_vec,"ax",@progbits
.option push
.option norvc
rnmi_entry:
  csrw 0x740, t0          # mnscratch ← t0
  csrw mscratch, t1
  li t0, 0x8000fff4
  lw t1, 0(t0)
  addi t1, t1, 1
  sw t1, 0(t0)
  csrr t1, mscratch
  csrr t0, 0x740
  .4byte 0x70200073       # mnret
.option pop
.section .rnmi_exc_vec,"ax",@progbits
rnmi_exc_entry:
  j fail

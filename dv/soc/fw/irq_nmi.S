# irq_nmi.S -- SoC 層定向測試：fast interrupt 與 Smrnmi 可回復 NMI（dv/soc/tb_m0_irq.sv，make soc-irq）
#   phase 1  APB timer → irq_fast_i[2]，direct mtvec：mcause = 0x8000_0012，handler 清除來源
#   phase 2  UART TX 門檻 → irq_fast_i[0]，vectored mtvec：進 base + 4×16，mcause = 0x8000_0010；mip[16] 反映輸入
#   phase 3  兩者同時 pending（MIE=0 時先備妥）：先取 fast[0]（mcause 16）再取 fast[2]（mcause 18）
#   phase 4  NMI handler 內（NMIE=0）執行 ecall → 導向 RNMI_EXC_VEC，mcause=11、mepc=ecall 位址、NMIE 仍為 0
#   phase 5  GPIO out[20] 經 tb 接到 nmi_i：RNMI 進 RNMI_VEC，NMIE=0、mncause=0x8000_0000、mnepc 在被打斷的迴圈內、
#            mepc/mcause 不變；撤除來源後 mnret 回原處，NMIE 回到 1，NMI 只進一次
# 結果：SRAM 0x8000_FFF8 = phase、0x8000_FFFC（tohost）= 1 PASS／3 FAIL。整個檔案以 norvc 組譯（位址可預期）。
  .equ GPIO,   0x10002000
  .equ UART,   0x10000000
  .equ TIMER,  0x10001000
  .equ PHASE,  0x8000fff8
  .equ TOHOST, 0x8000fffc
  .equ MNSCRATCH, 0x740
  .equ MNEPC,     0x741
  .equ MNCAUSE,   0x742
  .equ MNSTATUS,  0x744

.option norvc
.section .text.init,"ax",@progbits
.globl _start
_start:
  la t0, trap
  csrw mtvec, t0
  li sp, 0x8000fff0
  csrsi MNSTATUS, 8       # NMIE = 1
  li a0, PHASE
  li s0, GPIO
  li t1, 0x100000
  sw t1, 20(s0)           # GPIO OE[20]：NMI 請求線

  # ---------------------------------------------------------------- phase 1：timer → fast[2]（direct）
  li s1, 0x80000012
  li s2, 0
  li t0, 0x40000
  csrw mie, t0
  csrsi mstatus, 8
  li t0, TIMER
  li t1, 50
  sw t1, 0(t0)            # CH_LOAD0
  li t1, 11
  sw t1, 8(t0)            # CH_CTRL0：EN、one-shot、IE
1:
  beqz s2, 1b
  csrci mstatus, 8
  csrr t1, mip
  li t2, 0x40000
  and t1, t1, t2
  bnez t1, fail           # handler 已清除來源，mip[18] 必須回到 0
  li t1, 1
  sw t1, 0(a0)

  # ---------------------------------------------------------------- phase 2：UART → fast[0]（vectored）
  la t0, vtable
  ori t0, t0, 1
  csrw mtvec, t0
  li s7, 0
  li s8, 0
  li t0, 0x10000
  csrw mie, t0
  li t0, UART
  li t1, 1
  sw t1, 24(t0)           # IE.TXTHR：TX FIFO 空即 pending
  csrr t1, mip
  li t2, 0x10000
  and t1, t1, t2
  beqz t1, fail           # mip[16] 反映 irq_fast_i[0]
  csrsi mstatus, 8
1:
  beqz s8, 1b
  csrci mstatus, 8
  li t0, 1
  bne s7, t0, fail
  li t1, 2
  sw t1, 0(a0)

  # ---------------------------------------------------------------- phase 3：優先順序 fast[0] > fast[2]
  li s7, 0
  li s8, 0
  li t0, 0x50000
  csrw mie, t0
  li t0, TIMER
  li t1, 20
  sw t1, 0(t0)
  li t1, 11
  sw t1, 8(t0)
  li t2, 0x40000
1:
  csrr t1, mip
  and t1, t1, t2
  beqz t1, 1b             # 等 timer pending（MIE=0，不會被取用）
  li t0, UART
  li t1, 1
  sw t1, 24(t0)
  csrsi mstatus, 8
1:
  li t0, 2
  bne s8, t0, 1b
  csrci mstatus, 8
  li t0, 0x12
  bne s7, t0, fail        # 進入順序：UART（1）→ timer（2）
  li t1, 3
  sw t1, 0(a0)

  # ---------------------------------------------------------------- phase 4／5：NMI
  la t0, trap
  csrw mtvec, t0
  li t0, 0x1234
  csrw mepc, t0
  li t0, 0x2a
  csrw mcause, t0
  csrr s9, mepc           # RNMI 不得改動的 machine trap CSR（讀回值）
  csrr s10, mcause
  li s3, 0
  li s4, 0
  li s5, 0
  li s6, 0
  li t1, 0x100000
  sw t1, 4(s0)            # GPIO out[20] = 1 → nmi_i
nmi_loop:
  addi s4, s4, 1
  beqz s3, nmi_loop
  li t0, 1
  bne s3, t0, fail        # 只進一次
  csrr t0, MNSTATUS
  andi t0, t0, 8
  beqz t0, fail           # mnret 後 NMIE = 1
  la t0, nmi_loop
  beq s5, t0, 1f
  addi t0, t0, 4
  bne s5, t0, fail        # mnepc 指向被打斷的迴圈指令
1:
  beqz s4, fail
  li t1, 5
  sw t1, 0(a0)
  li t0, TOHOST
  li t1, 1
  sw t1, 0(t0)
2:
  j 2b

fail:
  li t0, TOHOST
  li t1, 3
  sw t1, 0(t0)
  j fail

# 一般 trap（direct）：phase 1 的 timer fast interrupt
trap:
  csrr t0, mcause
  bne t0, s1, fail
  li t0, TIMER
  sw zero, 8(t0)
  li t1, 1
  sw t1, 12(t0)           # CH_IS0 W1C
  addi s2, s2, 1
  mret

v_uart:
  csrr t0, mcause
  li t1, 0x80000010
  bne t0, t1, fail
  li t0, UART
  sw zero, 24(t0)
  slli s7, s7, 4
  addi s7, s7, 1
  addi s8, s8, 1
  mret

v_timer:
  csrr t0, mcause
  li t1, 0x80000012
  bne t0, t1, fail
  li t0, TIMER
  sw zero, 8(t0)
  li t1, 1
  sw t1, 12(t0)
  slli s7, s7, 4
  addi s7, s7, 2
  addi s8, s8, 1
  mret

# RNMI handler 本體（RNMI_VEC 只放一條跳躍）
rnmi_handler:
  csrr t0, MNSTATUS
  andi t0, t0, 8
  bnez t0, fail           # 進入後 NMIE = 0
  csrr t0, MNCAUSE
  li t1, 0x80000000
  bne t0, t1, fail
  csrr s5, MNEPC
  csrr t0, mepc
  bne t0, s9, fail        # RNMI 保留 mepc／mcause
  csrr t0, mcause
  bne t0, s10, fail
  bnez s6, fail
nmi_ecall:
  ecall                   # NMIE=0 → RNMI_EXC_VEC
  li t0, 1
  bne s6, t0, fail
  li t1, 4
  sw t1, 0(a0)
  sw zero, 4(s0)          # 撤除 NMI 來源
  li t0, 16
1:
  addi t0, t0, -1
  bnez t0, 1b             # 等 GPIO → 2-FF 同步 → irq_nm_i 落下（DCLS 的 shadow 另延遲 DELAY）
  addi s3, s3, 1
  .4byte 0x70200073       # mnret

rnmi_exc_handler:
  csrr t0, mcause
  li t1, 11
  bne t0, t1, fail        # ecall from M
  csrr t0, MNSTATUS
  andi t0, t0, 8
  bnez t0, fail           # 仍在 NMI handler 內
  la t1, nmi_ecall
  csrr t0, mepc
  bne t0, t1, fail
  li s6, 1
  addi t1, t1, 4
  jr t1

# vectored 表：base + 4×cause，例外（cause 0）與未使用的中斷都視為失敗
.section .text.vtable,"ax",@progbits
.balign 256
vtable:
  .rept 16
  j fail
  .endr
  j v_uart                # 16：fast[0] UART
  j fail                  # 17：fast[1] GPIO
  j v_timer               # 18：fast[2] APB timer
  .rept 13
  j fail
  .endr

.section .rnmi_vec,"ax",@progbits
  j rnmi_handler
.section .rnmi_exc_vec,"ax",@progbits
  j rnmi_exc_handler

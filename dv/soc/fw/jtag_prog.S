# jtag_prog.S -- JTAG 除錯 smoke 的目標程式（dv/soc/run_jtag.py，make soc-jtag）。從 Boot ROM 執行。
# loop 中等待除錯器經 SBA 把 go_flag 寫成 0x600DCAFE；除錯器另須寫 s2 = 0x5A5A1234（GPR）與
# mscratch = 0xC0FFEE00（CSR），然後 resume。全部符合 → tohost（0x8000_FFFC）= 1，否則 3。
# ndmreset 後程式從頭執行並清除 go_flag，可再測一次。
  .equ GO_FLAG, 0x80000100
  .equ KNOWN,   0x80000104
  .equ TOHOST,  0x8000fffc
.option norvc
.section .text.init,"ax",@progbits
.globl _start
_start:
  la t0, fail
  csrw mtvec, t0
  csrsi 0x744, 8          # mnstatus.NMIE = 1
  li s0, 0
  li s1, GO_FLAG
  sw zero, 0(s1)
  li s2, 0
  csrw mscratch, zero
  li t0, KNOWN
  li t1, 0xdeadbeef
  sw t1, 0(t0)
.globl loop
loop:
  addi s0, s0, 1
  lw t0, 0(s1)
  li t1, 0x600dcafe
  bne t0, t1, loop
  li t1, 0x5a5a1234
  bne s2, t1, fail
  csrr t2, mscratch
  li t1, 0xc0ffee00
  bne t2, t1, fail
  li t0, TOHOST
  li t1, 1
  sw t1, 0(t0)
1:
  j 1b
.globl fail
fail:
  li t0, TOHOST
  li t1, 3
  sw t1, 0(t0)
  j fail
.section .rnmi_vec,"ax",@progbits
  j fail
.section .rnmi_exc_vec,"ax",@progbits
  j fail

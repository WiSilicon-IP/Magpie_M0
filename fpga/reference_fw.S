.section .text.init
.globl _start
_start:
  la t0, fail
  csrw mtvec, t0
  csrsi 0x744, 8 # mnstatus.NMIE = 1（Smrnmi：reset 後為 0）
  li s0, 0x10002000 # GPIO to the APB mailbox
  li s1, 0x10000000 # M0 UART
  li s2, 0x10003000 # M0 I2C (reference FPGA only)

  li t0, 26
  sw t0, 16(s1)
  li t0, 15
  sw t0, 12(s1)
  li t0, 0x52
  sw t0, 20(s2)
  li t0, 3
  sw t0, 0(s2)
  li t0, -1
  sw t0, 20(s0)
  li t0, 0xc0010001
  sw t0, 4(s0)

  li t1, 0xaa11cc22
1:
  lw t0, 0(s0)
  bne t0, t1, 1b
2:
  lw t0, 4(s2)
  andi t0, t0, 0x100
  beqz t0, 2b
  lw t0, 28(s2)
  li t1, 0xa6
  bne t0, t1, fail
3:
  lw t0, 8(s1)
  andi t0, t0, 8
  bnez t0, 3b
  lw t0, 4(s1)
  li t1, 0x96
  bne t0, t1, fail
  xori t0, t0, 0xff
  sw t0, 0(s1)
  li t0, 0xc0010002
  sw t0, 4(s0)
4:
  j 4b

.balign 4
fail:
  li t0, 0x10002000
  li t1, -1
  sw t1, 20(t0)
  li t1, 0xc00100ff
  sw t1, 4(t0)
5:
  j 5b

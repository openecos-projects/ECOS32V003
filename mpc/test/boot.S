.option norvc
.global _start
_start:
  li t0, 0x40009000
  li t1, 1
  sw t1, 28(t0)       # MPC slot must not advertise local PLL control.
  lw t2, 28(t0)
  bnez t2, fail
  li t0, 0x10002000
  li t1, 0x55aa
  sw t1, -4(t0)
  sw zero, 0(t0)
  # DMA channel 0 copies one word across the bank boundary.
  li a0, 0x40002000
  addi a1, t0, -4
  sw a1, 0x48(a0)
  sw t0, 0x4c(a0)
  li a1, 1
  sw a1, 0x44(a0)
  li a1, 0xac1
  sw a1, 0x40(a0)
1:lw a1, 0x54(a0)
  andi a1, a1, 3
  bnez a1, 1b
  lw a1, 0x58(a0)
  bnez a1, fail
  lw t2, -4(t0)
  bne t2, t1, fail
  lw t2, 0(t0)
  bne t2, t1, fail
  # Force CH1 high on GPIO0 and wait for external BKIN to clear MOE.
  li a0, 0x40003000
  li a1, 33
  sw a1, 0(a0)
  li a2, 0x40008000
  li a1, 0x50
  sw a1, 24(a2)
  li a1, 1
  sw a1, 32(a2)
  li a1, 0xb000
  sw a1, 68(a2)
2:lw a1, 68(a2)
  li a3, 0x8000
  and a1, a1, a3
  bnez a1, 2b
  sw zero, 0(a0)
  li t0, 0x40000000
  sw t1, 0(t0)
  li t2, 0xffff
  sw t2, 8(t0)
fail:
  j fail

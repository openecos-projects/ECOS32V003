.option norvc
.global _start
_start:
  li t0, 0x40009000
  li a0, 0x4000a000
  lw t2, 20(t0)
  li t1, 5
  beq t2, t1, recovered
  li t1, 1
  bne t2, t1, fail
  # Commit a backup marker before WWDG. The warm reset must relock DBP.
  li a6,0x40016000
  li a7,0x40015000
  sw t1,0(a6)
  li t2,0x53ab
  sw t2,4(a7)
  # Leave a nonempty checksum for the watchdog reset to clear.
  li a5, 0x4000c000
  sw t1, 0(a5)
  lw t2, 0(a5)
  beqz t2, fail
  # Gate all eight peripherals, arm for 64 * 16 clocks and stop feeding.
  li t1, 255
  sw t1, 8(t0)
  lw t2, 36(t0)
  bnez t2, fail
  li a4, 0x10000000
  sw zero, 0(a4)
  # Route the watchdog warning to PLIC ID 18 and poll the claim register.
  li a1, 0xe1000000
  li a2, 0xe1002000
  li a3, 0xe1200004
  li t1, 3
  sw t1, 72(a1)
  li t1, 0x40000
  sw t1, 0(a2)
  li t1, 0x10030
  sw t1, 8(a0)
  li t1, 0x00400040
  sw t1, 4(a0)
  li t1, 0x57570001
  sw t1, 0(a0)
4:lw t2, 0(a3)
  beqz t2, 4b
  li t1, 18
  bne t1, t2, fail
  sw t2, 0(a4)
  li t1, 2
  sw t1, 12(a0)
  sw t2, 0(a3)
3:j 3b
recovered:
  li a6,0x40016000
  li a7,0x40015000
  lw t2,0(a6)
  bnez t2,fail
  sw zero,4(a7)
  lw t2,4(a7)
  li t1,0x53ab
  bne t1,t2,fail
  li a5, 0x4000c000
  lw t2, 0(a5)
  bnez t2, fail
  # CRC-32/ISO-HDLC check string 123456789, last byte without padding.
  li t1, 0x34333231
  sw t1, 0(a5)
  li t1, 0x38373635
  sw t1, 0(a5)
  li t1, 0x39
  sb t1, 0(a5)
  lw t2, 0(a5)
  li t1, 0xcbf43926
  bne t2, t1, fail
  li a4, 0x10000000
  lw t2, 0(a4)
  li t1, 18
  bne t1, t2, fail
  li a1, 0xe1002000
  lw t2, 0(a1)
  bnez t2, fail
  li a1, 0xe0001000
  lw t2, 0(a1)
  beqz t2, fail
  li t1, 1
  sw t1, 16(a1)
  lw t2, 16(a1)
  bne t1, t2, fail
  sw zero, 16(a1)
  lw t2, 12(a0)
  bnez t2, fail
  lw t2, 0(t0)
  li t1, 255
  bne t2, t1, fail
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
  # Software event -> GTIM ITR1 one-shot -> TRGO update -> DMA20.
  li a2, 0x40004000
  li a3, 0x4000d000
  li a1, 15
  sw a1, 44(a2)
  li a1, 8
  sw a1, 0(a2)
  li a1, 0x20
  sw a1, 4(a2)
  li a1, 0x16
  sw a1, 8(a2)
  li a1, 35
  sw a1, 0(a3)
  li a1, 33
  sw a1, 8(a3)
  li a1, 20
  sw a1, 0x50(a0)
  li a1, 0xac1
  sw a1, 0x40(a0)
  li a1, 1
  sw a1, 0x24(a3)
1:lw a1, 0x54(a0)
  andi a1, a1, 3
  bnez a1, 1b
  lw a1, 0x58(a0)
  bnez a1, fail
  lw a1, 0x20(a3)
  li a2, 5
  bne a1, a2, fail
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
  li t0, 0x40011000
  sw t1, 0(t0)
  li t2, -1
  sw t2, 8(t0)
  li t0, 0x40012000
  li a1, 0x96
  sw a1, 0(t0)
  sw t2, 8(t0)
  li t0, 0x40000000
  sw t1, 0(t0)
  li t2, 0xffff
  sw t2, 8(t0)
fail:
  j fail

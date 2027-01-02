.option norvc
.global _start
_start:
  li t2,0x1fff0000
  li t3,0x20000000
  lw t4,0(t2)
  lw t5,0(t3)
  bne t4,t5,failed
  beqz t4,failed
  li t0,0x40001000
  li t1,75
  sw t1,4(t0)   # 'K' proves that SRAM code ran after the ROM ACK
failed:
  j .
  .section .rodata
  .byte 0x55    # exercise the unaligned payload tail

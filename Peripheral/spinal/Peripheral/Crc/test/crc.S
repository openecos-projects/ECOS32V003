# Boot-style stream from XIP: same nine bytes, different access widths.
  li a0,0x4000c000
  check a0,0,0
  check a0,4,0
  la a1,crc_message
  lw t0,0(a1)
  sw t0,0(a0)
  check a0,0,0x9be3e0a3
  lhu t0,4(a1)
  sh t0,0(a0)
  lhu t0,6(a1)
  sh t0,0(a0)
  check a0,0,0x9ae0daaf
  lbu t0,8(a1)
  sb t0,0(a0)
  check a0,0,0xcbf43926
  put a0,4,1
  check a0,0,-1
  li a2,9
crc_loop:
  lbu t0,0(a1)
  sb t0,0(a0)
  addi a1,a1,1
  addi a2,a2,-1
  bnez a2,crc_loop
  check a0,0,0x0376e6e7
  put a0,4,0
  check a0,0,0
  j crc_done
.balign 4
crc_message:
  .ascii "123456789"
.balign 4
crc_done:

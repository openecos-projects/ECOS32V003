# Boot twice from XIP. RCC must retain the IWDG cause across a stopped clock.
.option norvc
.global _start
.macro put off,value,port
  li t0,\value
  sw t0,\off(\port)
.endm
_start:
  li s0,0x40009000
  li s1,0x4000b000
  li s2,0x40017000
  li s3,0x10000000
  li s4,0x40002000
  li s5,0x40011000
  lw t0,36(s2)
.ifdef EXTERNAL
  li t1,3
.else
  li t1,1
.endif
  bne t0,t1,fail
  lw t0,20(s0)
  li t1,17
  beq t0,t1,reboot
  li t1,1
  bne t0,t1,fail
  li a0,0x40016000
  li a1,0x40015000
  put 0,1,a0
  put 40,0xb00b,a1
  # DMA cannot spoof the feed key even when the peripheral is unlocked.
  put 4,0xaaaa,s3
  put 0,0x5555,s1
  put 0x48,0x4000b000,s4
  put 0x4c,0x10000004,s4
  put 0x44,1,s4
  put 0x40,0xa11,s4
1:lw t0,0x54(s4)
  andi t0,t0,3
  bnez t0,1b
  lw t0,0x58(s4)
  li t1,3
  bne t0,t1,fail
  put 4,0,s1
  put 8,1,s1
  put 0,0xcccc,s1
1:lw t0,12(s1)
  li t1,2
  bne t0,t1,1b
  put 0,0xaaaa,s1
1:lw t0,12(s1)
  bne t0,t1,1b
  put 0,1,s5
  put 8,1,s5
  put 0,71,s3
1:j 1b
reboot:
  li a0,0x40016000
  li a1,0x40015000
  lw t0,0(a0)
  bnez t0,fail
  lw t0,40(a1)
  li t1,0xb00b
  bne t0,t1,fail
  lw t0,0(s3)
  li t1,71
  bne t0,t1,fail
  lw t0,12(s1)
  bnez t0,fail
  put 20,1,s0
  lw t0,20(s0)
  bnez t0,fail
  put 0,72,s3
1:j 1b
fail:
  put 0,-1,s3
  j fail

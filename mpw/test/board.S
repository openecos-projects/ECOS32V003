# Execute directly from off-chip NOR. Observe milestones on GPIO C.
.option norvc
.global _start
.macro put reg,off,v
  li t0,\v
  sw t0,\off(\reg)
.endm
.macro expect reg,off,v
  lw t1,\off(\reg)
  li t2,\v
  bne t1,t2,fail
.endm
.macro show v
  put s2,0,\v
  put s2,8,255
.endm
_start:
  li s0,0x40009000
  li s1,0x4000e000
  li s2,0x40012000
  li s3,0x40015000
  li s4,0x40016000
  li s5,0x4000b000
  li s6,0x40000000
  li s7,0x40011000
  li s8,0x40017000
  expect s0,48,100000000
  expect s0,52,(2+MODE)
  expect s8,56,40000
  expect s1,32,1
  expect s4,0,0
  lw t0,20(s0)
  li t1,3
  beq t0,t1,warm
  li t1,19
  beq t0,t1,timeout
  expect s0,20,1
  put s4,0,1
  put s3,4,0x1a55
  # Both banks and the entire DQ path carry independently checked patterns.
  li a0,0x10001ffc
  put a0,0,0x12345678
  put a0,4,0x87654321
  expect a0,0,0x12345678
  expect a0,4,0x87654321
  # Copy the probe into SRAM so a bad timing selection cannot corrupt the PC.
  li a0,0x10000100
  mv a1,a0
  la a2,probe
  la a3,probe_end
1:lw t0,0(a2)
  sw t0,0(a1)
  addi a1,a1,4
  addi a2,a2,4
  bne a2,a3,1b
  fence iorw,iorw
  la a4,pattern
  jalr ra,0(a0)
  bnez a0,fail
  expect s1,32,0x100
  put s6,0,0xa55a
  put s7,0,0x5aa5
  put s6,8,65535
  put s7,8,65535
  expect s6,4,0xa55a
  expect s7,4,0x5aa5
  show 0x81
1:j 1b
warm:
  expect s3,4,0x1a55
  put s4,0,1
  put s3,48,1
  show 0x82
1:lw t0,52(s3)
  andi t0,t0,256
  beqz t0,1b
  expect s3,4,0
  put s5,0,0x5555
  put s5,4,0
  put s5,8,1
  put s5,0,0xcccc
1:lw t0,12(s5)
  li t1,2
  bne t0,t1,1b
  show 0x83
1:j 1b
timeout:
  expect s3,4,0
  expect s5,12,0
  show 0x84
1:j 1b
fail:
  show 0xee
1:j 1b
.balign 4
probe:
  put s1,32,0x100
  fence iorw,iorw
  lw t0,32(s1)
  li t1,0x100
  bne t0,t1,restore
  lw t0,64(a4)
  li t1,0x390e5bc7
  bne t0,t1,restore
  lw t0,0(a4)
  li t1,0xc10a835f
  bne t0,t1,restore
  li a0,0
  ret
restore:
  put s1,32,1
  fence iorw,iorw
  li a0,1
  ret
probe_end:
.balign 64
pattern:
  .word 0xc10a835f
  .space 60
  .word 0x390e5bc7

# Simulation-only SRAM payload. Operates on sector 0 of the testbench NOR.
.option norvc
.global _start
_start:
  li s0,0x4000e000
  li s1,0x46534c48
  li a0,255
  jal ra,command
  li a0,0x9f
  jal ra,command
  lw t0,16(s0)
  li t1,0xef4018
  bne t0,t1,fail
  sw zero,4(s0)
  sw s1,0(s0)
  li a0,0x20
  jal ra,command
  la s2,image
  li t0,32
  sw t0,8(s0)
  li t1,0
1:add t2,s2,t1
  lw t3,0(t2)
  sw t3,12(s0)
  addi t1,t1,4
  bne t1,t0,1b
  sw s1,0(s0)
  li a0,2
  jal ra,command
  li s3,0
2:sw s3,4(s0)
  li a0,3
  jal ra,command
  lw t0,16(s0)
  add t1,s2,s3
  lw t2,0(t1)
  bne t0,t2,fail
  addi s3,s3,4
  li t0,32
  bne s3,t0,2b
  li t0,0x40001000
  li t1,75
  sw t1,4(t0)
fail: j fail
command:
  sw a0,20(s0)
3:lw t0,0(s0)
  andi t1,t0,1
  bnez t1,3b
  andi t0,t0,30
  li t1,2
  bne t0,t1,fail
  ret
.balign 4
image:
  li t0,0x40000000
  li t1,2
  sw t1,0(t0)
  li t1,3
  sw t1,8(t0)
  j .
  nop
  nop

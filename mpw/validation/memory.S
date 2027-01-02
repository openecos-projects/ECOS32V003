# Destructive power-on test. Boot from the NOR; execute each pass from the
# opposite bank so instruction reads cannot mask a write to the bank under test.
.option norvc
.global _start
_start:
  li s0,0x10000000
  li s1,0x10002000
  li s2,0x10005000
  li s3,0x40012000
  li s4,0x40009000
  lw t0,52(s4)
  li t1,(2+MODE)
  bne t0,t1,fail
  li t0,255
  sw t0,8(s3)
  mv a0,s0
  mv a1,s1
  mv a2,s1
  jal ra,copy
  li t0,0x61
  sw t0,0(s3)
  mv a0,s1
  mv a1,s2
  mv a2,s0
  jal ra,copy
  li t0,0x62
  sw t0,0(s3)
  # A full-bank alias would also corrupt the running code. Verify two
  # different signatures and their untouched byte lanes around the boundary.
  li t0,0xa5a55a5a
  sw t0,-4(s1)
  not t0,t0
  sw t0,0(s1)
  sb zero,-2(s1)
  sh zero,2(s1)
  lw t0,-4(s1)
  li t1,0xa5005a5a
  bne t0,t1,fail
  lw t0,0(s1)
  li t1,0xa5a5
  bne t0,t1,fail
  li t0,0x63
  sw t0,0(s3)
1:j 1b
fail:
  li t0,0xee
  sw t0,0(s3)
  sw t0,8(s3)
1:j 1b
copy:
  la t0,march
  la t1,end_march
  mv t2,a2
1:lw t3,0(t0)
  sw t3,0(t2)
  addi t2,t2,4
  addi t0,t0,4
  bne t0,t1,1b
  fence iorw,iorw
  la a3,fail
  jr a2
.macro pass backwards,expected,next
  li t1,\expected
  li t2,\next
  .if \backwards
    mv t0,a1
  1:addi t0,t0,-4
  .else
    mv t0,a0
  1:
  .endif
  lw t3,0(t0)
  bne t1,t3,bad
  sw t2,0(t0)
  .if \backwards
    bne t0,a0,1b
  .else
    addi t0,t0,4
    bne t0,a1,1b
  .endif
.endm
march:
  mv t0,a0
1:sw zero,0(t0)
  addi t0,t0,4
  bne t0,a1,1b
  pass 0,0,-1
  pass 0,-1,0
  pass 1,0,-1
  pass 1,-1,0
  mv t0,a0
1:lw t3,0(t0)
  bnez t3,bad
  addi t0,t0,4
  bne t0,a1,1b
  ret
bad:
  jr a3
end_march:

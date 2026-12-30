# Real Darch XIP exercise of the three backup-domain pages. No RAM initialization.
.option norvc
.global _start
.macro put base,off,value
  li t0,\value
  sw t0,\off(\base)
.endm
.macro check base,off,value
  lw t1,\off(\base)
  li t2,\value
  bne t1,t2,failed
.endm
.macro rtcwait
  jal ra,wait_ready
.endm
.macro rtcwrite offset,value
  put s0,\offset,\value
  rtcwait
.endm
_start:
  li s0,0x40014000
  li s1,0x40015000
  li s2,0x40016000
  li s3,0x10000000
  li s4,0x40010000
  li s5,0x40003000
  li s6,0x40009000
  li s7,0xe1000000
  li s8,0xe1002000
  li s9,0xe1200004
  li s10,0x40002000
  li s11,0x40017000
  check s11,52,7
.ifdef EXTERNAL
  check s11,56,40000
.else
  check s11,56,32768
.endif
  check s2,0,0
  lw t0,20(s6)
  andi t0,t0,8
  bnez t0,resumed
  check s6,20,1
  put s3,0,80
  put s1,4,42
  check s1,4,0
  put s2,0,1
  .irp n,1,2,3,4,5,6,7,8,9,10
    put s1,(4*\n),(0x7010+\n)
  .endr
  # DMA must not bypass DBP, even while backup writes are enabled.
  .irp addr,0x40014010,0x40015004,0x40016014
    put s10,0x48,\addr
    put s10,0x4c,0x10000000
    put s10,0x44,1
    put s10,0x40,0xa11
1:lw t0,0x54(s10)
    andi t0,t0,3
    bnez t0,1b
    check s10,0x58,3
  .endr
  rtcwait
  rtcwrite 8,7
  rtcwrite 16,-2
  rtcwrite 20,0
  rtcwrite 24,1
  put s6,24,0x52535401
  j failed
resumed:
  check s6,20,9
  rtcwait
  check s0,16,-2
  check s0,8,7
  check s0,20,0
  check s0,24,1
  put s1,4,0
  .irp n,1,2,3,4,5,6,7,8,9,10
    check s1,(4*\n),(0x7010+\n)
  .endr
  put s2,0,1
  put s2,4,14
  put s2,16,1023
  put s2,8,2
  check s2,8,2
  # No CPU idle handshake is available on this integration.
  lw t1,12(s2)
  andi t1,t1,0x700
  bnez t1,failed
  put s4,0,0x07000000
  put s7,112,4
  put s8,0,0x10000000
  put s5,156,98
  put s1,44,256
  rtcwrite 0,13
  put s3,0,81
1:lw t0,16(s4)
  li t1,0x03000000
  bne t0,t1,1b
  check s9,0,28
  check s2,8,0
  check s2,16,6
  rtcwrite 0,0
  check s0,4,7
  rtcwrite 4,7
  put s4,4,0x03000000
  put s9,0,28
  put s2,16,1023
  check s2,16,0
  put s1,52,4
  put s1,48,1
  put s3,0,82
1:lw t0,16(s4)
  beqz t0,1b
  check s9,0,28
  check s1,52,0x304
  check s2,16,8
  .irp n,1,2,3,4,5,6,7,8,9,10
    check s1,(4*\n),0
  .endr
  put s1,4,42
  check s1,4,0
  put s1,52,7
  check s1,52,4
  put s1,4,42
  check s1,4,42
  put s4,4,0x04000000
  put s9,0,28
  check s9,0,0
  put s2,20,0xbacc0001
  rtcwait
  check s1,4,0
  check s1,48,0
  check s1,52,0
  check s0,16,0
  check s0,20,-1
  check s0,24,0
  check s6,20,9
  put s2,0,0
  put s3,0,83
1:j 1b
wait_ready:
  li t4,4096
1:lw t0,28(s0)
  andi t0,t0,3
  li t3,2
  beq t0,t3,2f
  addi t4,t4,-1
  bnez t4,1b
  j failed
2:ret
failed:
  sw t1,8(s3)
  sw t2,12(s3)
  put s3,0,-1
  j failed

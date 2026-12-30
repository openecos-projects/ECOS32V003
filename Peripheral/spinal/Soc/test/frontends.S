# XIP integration firmware, matched to SocWithFrontends only.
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
.macro irqdone mask
  check s9,0,28
  put s6,4,\mask
  put s9,0,28
  check s9,0,0
.endm
.macro usbwait expected
1:lw t1,20(s2)
  beqz t1,1b
  li t2,\expected
  bne t1,t2,failed
  put s2,20,2047
  irqdone 0x40000000
.endm
.macro scan cmd
  put s1,0,\cmd
1:lw t0,44(s1)
  beqz t0,1b
  put s1,44,1
.endm
_start:
  li s0,0x40030000
  li s1,0x40031000
  li s2,0x40032000
  li s3,0x10000000
  li s4,0x40002000
  li s5,0x4000d000
  li s6,0x40010000
  li s7,0xe1000000
  li s8,0xe1002000
  li s9,0xe1200004
  li s10,0x40009000
  li s11,0x40008000
  li a0,0x40017000
  check a0,52,63
  check s10,92,0xfffff
  put s7,112,5
  put s8,0,0x10000000
  put s6,0,0x70000000
  put s3,0,91
  # One ATIM software update launches a ten-channel hardware sequence.
  put s11,4,32
  put s5,16,34
  put s4,0x48,0x40030010
  put s4,0x4c,0x10002000
  put s4,0x44,10
  put s4,0x50,52
  put s4,0x40,0xa81
  put s0,28,9
  put s0,32,0x76543210
  put s0,36,0x98
  put s0,40,6
  put s0,44,0x01080000
  put s0,12,0x14
  put s0,0,0x35
  put s11,20,1
1:lw t1,0(s4)
  andi t1,t1,13
  beqz t1,1b
  check s4,0,3
  check s4,0x44,0
  check s0,8,0x14
  li t0,0x10002000
  li t2,0x100
1:lw t1,0(t0)
  bne t1,t2,failed
  addi t0,t0,4
  addi t2,t2,1
  li t3,0x10a
  bne t2,t3,1b
  put s0,8,0x14
  irqdone 0x10000000
  put s0,4,2
1:lw t0,8(s0)
  andi t0,t0,2
  beqz t0,1b
  # Keep the injected result live. DMA52 may only consume the regular DR.
  put s4,0x44,1
  .irp invalid,0xa11,0xa41,0x801,0x901
    put s4,0x40,\invalid
1:  lw t0,0x54(s4)
    andi t0,t0,3
    bnez t0,1b
    check s4,0x58,3
  .endr
  put s4,0x48,0x40030014
  put s4,0x40,0xa01
1:lw t0,0x54(s4)
  andi t0,t0,3
  bnez t0,1b
  check s4,0x58,3
  check s0,20,0x106
  # With no pending EOC, reserve DMA52 on channel 0 and reject a second owner.
  put s4,0x48,0x40030010
  put s4,0x40,0xa01
  put s4,0x68,0x40030010
  put s4,0x6c,0x10002000
  put s4,0x64,1
  put s4,0x70,52
  put s4,0x60,0xa01
  check s4,0x78,1
  check s4,0x54,1
  put s4,0x40,0
  put s3,0,92
  put s1,4,1023
  put s1,20,2
  put s1,48,3
  scan 2
  check s1,128,1000
  check s1,164,1009
  put s3,0,93
  scan 1
  check s1,28,0
  scan 1
  check s1,28,513
  check s1,32,513
  put s1,32,513
  irqdone 0x20000000
  put s3,0,94
  scan 1
  scan 1
  check s1,28,0
  check s1,36,513
  put s1,36,513
  irqdone 0x20000000
  # Host sends OUT, then receives DATA0 in response to an IN token.
  put s3,0,95
  put s2,0,7
  put s2,4,0x107
  put s2,64,0x67452301
  put s2,8,4
  put s2,12,1
  usbwait 1
  put s2,12,2
  usbwait 1
  check s2,128,0x12345678
  # Change role to device EP0 and accept a standard 8-byte SETUP.
  put s2,0,0
  put s2,4,0
  put s2,0,5
  put s3,0,96
  usbwait 0x401
  check s2,128,0x01000680
  check s2,132,0x00120000
  # EP0 GET_DESCRIPTOR control read. IDs here are simulation-only placeholders.
  put s2,64,0x02000112
  put s2,68,0x40000000
  put s2,72,0x00010000
  put s2,76,0x00000100
  put s2,80,0x0100
  put s2,8,18
  put s2,12,2
  put s3,0,98
  usbwait 1
  put s2,12,1
  put s3,0,99
  usbwait 1
  check s2,28,0
  # Stall all three adapters. Busy IPs must keep running despite CLR_ALL.
  put s3,0,101
  put s0,0,0
  put s0,12,0
  put s0,24,0x80000000
  put s0,0,1
  put s1,12,32768
  put s2,0,0
  put s2,24,16384
  put s2,0,7
  put s0,4,1
  put s1,0,1
  put s2,12,2
  put s10,72,0xe0000
  check s10,64,0x1ffff
  check s10,84,0xfffff
  # Independent adapter reset pulses cancel the two outstanding samples.
  put s10,76,0x20000
  check s10,84,0xdffff
  check s0,0,0
  check s1,4,1023
  check s2,0,7
  put s10,76,0x40000
  check s10,84,0x9ffff
  check s1,4,0
  check s2,0,7
  # The USB peer stays silent. No CPU access to USB until it gates itself.
1:lw t1,84(s10)
  li t2,0x1ffff
  bne t1,t2,1b
  usbwait 0x40
  put s10,76,0x80000
  check s10,80,0
  check s2,0,0
  check s10,84,0x1ffff
  put s10,68,0xe0000
  check s10,84,0xfffff
  put s3,0,97
1:j 1b
failed:
  sw t1,8(s3)
  sw t2,12(s3)
  put s3,0,-1
  j failed

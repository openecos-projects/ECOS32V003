# XIP spot checks at the 109-bit slot boundary. No hierarchical stimulus.
.option norvc
.global _start
.macro put base,off,v
  li t0,\v
  sw t0,\off(\base)
.endm
.macro check base,off,v
  lw t1,\off(\base)
  li t2,\v
  bne t1,t2,failed
.endm
.macro walk port,width
  put \port,8,-1
  li t3,1
  li t4,(1<<\width)
1:sw t3,0(\port)
  lw t1,4(\port)
  bne t1,t3,failed
  slli t3,t3,1
  bne t3,t4,1b
  sw zero,0(\port)
  sw zero,8(\port)
.endm
.macro arm ch,port,off,ma,req,ctrl
  addi t0,\port,\off
  sw t0,(0x48+32*\ch)(s4)
  put s4,(0x4c+32*\ch),\ma
  put s4,(0x50+32*\ch),\req
  put s4,(0x44+32*\ch),1
  put s4,(0x40+32*\ch),\ctrl
.endm
.macro complete ch
1:lw t0,(0x54+32*\ch)(s4)
  andi t0,t0,3
  bnez t0,1b
  check s4,(0x58+32*\ch),0
  check s4,(0x44+32*\ch),0
.endm
.macro serial port,off,req,flags
  sw zero,4(s3)
  arm 0,\port,\off,0x10000004,\req,1
  arm 1,\port,\off,0x10000000,(\req+1),\flags
  complete 1
  complete 0
  check s3,4,0xa5
.endm
.macro busIdle
1:lw t0,16(s8)
  andi t0,t0,5
  bnez t0,1b
.endm
_start:
  li s0,0x40000000
  li s1,0x40011000
  li s2,0x40012000
  li s3,0x10000000
  li s4,0x40002000
  li s5,0x40020000
  li s6,0x40021000
  li s7,0x40022000
  li s8,0x40023000
  li s9,0x40003000
  li s10,0x40009000
  li s11,0x4000d000
  walk s0,16
  walk s1,16
  walk s2,8
  # Observe independent clocks and automatic MMIO wake for bits 8..16.
  put s10,72,0x1ff00
  check s10,84,255
  check s5,0,0
  check s6,0,0
  check s7,0,0
  check s8,0,1
  put s10,68,0x1ff00
  check s10,84,0x1ffff
  put s3,0,0xa5
  put s9,64,79
  put s9,68,84
  put s9,576,17
  put s9,596,18
  put s5,0,19
  put s6,0,23
  serial s5,4,32,17
  serial s6,4,34,17
  put s7,0,3
  serial s7,8,36,0x4011
  # I2C2, TX streaming followed by RX NACK/STOP with internal ACK loop.
  put s9,72,96
  put s9,76,97
  put s9,640,19
  put s9,644,20
  put s8,0,3
  put s8,4,15
  put s8,12,1
  busIdle
  arm 0,s8,8,0x10000000,39,17
  put s8,40,1
  complete 0
  busIdle
  put s8,12,1
  busIdle
  arm 0,s8,20,0x10000004,38,1
  put s8,40,0x30001
  complete 0
  busIdle
  check s3,4,0
  # Software-generated update, CC1..4 and trigger on both new timers.
  .irp idx,0,1
    li a0,(0x40024000+4096*\idx)
    put a0,12,0x5f00
    .irp k,0,1,2,3,4,5
      sw zero,4(s3)
      arm 0,s3,0,0x10000004,(40+6*\idx+\k),0xa01
      .if \k == 5
        put a0,20,64
      .else
        put a0,20,(1<<\k)
      .endif
      complete 0
      check s3,4,0xa5
    .endr
    put a0,12,0
    put a0,4,32
    put a0,8,0x17
    put a0,0,1
    put s11,(20+4*\idx),35
    put s11,(8+4*\idx),(84+\idx)
    put s11,36,(32<<\idx)
    check a0,36,1
    put a0,20,1
    lw t1,32(s11)
    andi t1,t1,(4<<\idx)
    beqz t1,failed
  .endr
  # Wire SPI1 master to SPI2 slave through actual slot IO, 16 clocks/half.
  # GPIO20=SCK, 21=CS, 22=MOSI, 23=MISO. The test bench wires CS to io_in[55].
  li a0,0x40005000
  put s7,0,4
  put s9,80,22
  put s9,84,23
  put s9,88,24
  put s9,92,92
  put s9,612,21
  put s9,620,23
  put s9,356,24
  put s7,8,0x96
  put a0,4,15
  put a0,16,0x0808
  put a0,0,64
  put a0,8,0x3c
1:lw t0,12(a0)
  andi t0,t0,1
  bnez t0,1b
  check a0,8,0x96
  check s7,8,0x3c
  # Hold I2C2 SCL low while I2C1 completes a byte on independent pins.
  li a0,0x40006000
  put s9,96,26
  put s9,100,27
  put s9,360,25
  put s9,364,26
  put a0,4,15
  put a0,0,3
  put s8,16,4
  put s2,0,128
  put s2,8,128
  put s8,12,1
  put a0,12,1
  put a0,8,0x39
  put a0,12,2
1:lw t0,16(a0)
  andi t0,t0,1
  bnez t0,1b
  check a0,32,2
  lw t1,16(s8)
  andi t1,t1,0x45
  li t2,1
  bne t1,t2,failed
  put s2,0,0
  busIdle
  put s8,12,16
  put a0,12,16
  busIdle
  check s8,16,0xc2
  put s0,0,0x6d39
  put s0,8,0xffff
1:j 1b
failed:
  sw t1,8(s3)
  sw t2,12(s3)
  put s0,0,0xdead
  put s0,8,0xffff
1:j 1b

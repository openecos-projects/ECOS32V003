# Single image for all integer-MHz SoC builds. No stack or RAM scratch area.
.option norvc
.section .text
.global _start
_start:
  li s0,0x40001000          # UART
  li s1,0x4000c000          # CRC
  li s2,0xe0001000          # CLINT MTIME_LO, microseconds
  li s3,0x10000000          # SRAM entry
  li t0,0x40009000
  lw t1,48(t0)              # configured slot clock in Hz
  li t2,57600
  add t1,t1,t2
  li t2,115200
  divu t1,t1,t2
  addi t1,t1,-1
  sw t1,0(s0)
  li t0,0x40003000
  li t1,1
  sw t1,368(t0)             # MUX input slot 28 from GPIO1
  li t1,16
  sw t1,0(t0)               # GPIO0 drives UART TX
  li s8,250000              # inter-byte timeout, modulo 2^32
ready:
  li a0,0x52                # R
  jal ra,send
sync:
  lw t0,8(s0)
  andi t1,t0,4
  bnez t1,reject
  andi t0,t0,2
  beqz t0,sync
  lw a0,4(s0)
  li t0,0x45                # E
  bne a0,t0,sync
  jal ra,get
  li t0,0x43
  bne a0,t0,reject
  jal ra,get
  li t0,0x4f
  bne a0,t0,reject
  jal ra,get
  li t0,0x53
  bne a0,t0,reject
  jal ra,word
  mv s4,a0
  # Consume the entire fixed-size header before responding to a bad length.
  jal ra,word
  mv s5,a0
  li t0,4
  bltu s4,t0,reject
  li t0,0x5000
  bltu t0,s4,reject
  li a0,0x47                # G: header accepted, send payload
  jal ra,send
  mv s6,s3
  add s7,s3,s4
receive:
  jal ra,get
  sb a0,0(s6)
  addi s6,s6,1
  bltu s6,s7,receive
  # Verify the bytes read back from SRAM, including any non-word tail.
  sw zero,4(s1)
  mv s6,s3
verify:
  lbu t0,0(s6)
  sb t0,0(s1)
  addi s6,s6,1
  bltu s6,s7,verify
  lw t0,0(s1)
  bne t0,s5,reject
  lw t0,8(s0)
  andi t0,t0,4
  bnez t0,reject
  li a0,0x06                # ACK
  jal ra,send
  li sp,0x10005000
  mv a0,s4
  jr s3
reject:
  li t0,4
  sw t0,16(s0)              # W1C framing/overrun
  li a0,0x15                # NAK
  jal ra,send
  j ready
word:
  mv t6,ra
  li t3,0
  li t4,0
1:jal ra,get
  sll a0,a0,t4
  or t3,t3,a0
  addi t4,t4,8
  li t5,32
  bltu t4,t5,1b
  mv a0,t3
  jr t6
get:
  lw t2,0(s2)
2:lw t0,8(s0)
  andi t1,t0,4
  bnez t1,reject
  andi t1,t0,2
  bnez t1,3f
  lw t0,0(s2)
  sub t0,t0,t2
  bltu t0,s8,2b
  j reject
3:lw a0,4(s0)
  ret
send:
  sw a0,4(s0)
4:lw t0,8(s0)
  andi t0,t0,1
  beqz t0,4b
  ret

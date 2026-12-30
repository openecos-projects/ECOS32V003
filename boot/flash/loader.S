# RV32IM SRAM stage two. No stack. DMA0 writes bank 1; code executes in bank 0.
.option norvc
.global _start
_start:
  li s0,0x40001000              # UART configured by ROM
  li s1,0x40002000              # DMA
  li s2,0x4000c000              # CRC
  li s3,0x4000e000              # NOR
  li s4,0xe0001000              # MTIME low, us
  li s5,0x10002000              # current packet, alternate using bit 9
  li t0,0x40009000
  lw s6,48(t0)
  li s7,5
  li t0,100000000
  bne s6,t0,1f
  li s7,10
1:li a0,0x46                    # F, max rate in Mbaud
  call send
  mv a0,s7
  call send
  call recv
  bgtu a0,s7,protocol_error
  li t0,1
  beq a0,t0,rate_ok
  li t0,5
  beq a0,t0,rate_ok
  li t0,10
  bne a0,t0,protocol_error
rate_ok:
  li t0,1000000
  mul t0,t0,a0
  divu s7,s6,t0
  addi s7,s7,-1
  li a0,0x53                    # S at old rate, wait until TX idle
  call send
  sw s7,0(s0)
  call recv
  li t0,0x55
  bne a0,t0,protocol_error
  lw t0,0(s3)
  andi t0,t0,64
  beqz t0,device_error
  li a0,255                     # escape continuous read
  call command
  li a0,0xab                   # release deep power-down
  call command
  lw t3,0(s4)
1:lw t0,0(s4)
  sub t0,t0,t3
  li t1,6
  bltu t0,t1,1b
wait_idle:
  li a0,5
  call command
  lw t0,16(s3)
  andi t1,t0,1
  beqz t1,idle
  lw t0,0(s4)
  sub t0,t0,t3
  li t1,1000000
  bltu t0,t1,wait_idle
  j device_error
idle:
  andi t0,t0,0x7c               # BP, TB, SEC
  bnez t0,device_error
  li a0,0x35
  call command
  lw t0,16(s3)
  andi t0,t0,0x40               # CMP
  bnez t0,device_error
  # Restrict to W25Q32/64/128-style profiles. JEDEC density must agree
  # with the first SFDP parameter table, NOR geometry and address width.
  li a0,159
  call command
  lw t0,16(s3)
  li t1,0xef4016
  sub t0,t0,t1
  li t1,2
  bgtu t0,t1,device_error
  li tp,0x400000
  sll tp,tp,t0
  li a0,0
  call sfdp
  li t0,0x50444653
  bne a0,t0,device_error
  li a0,4
  call sfdp
  srli t0,a0,8
  andi t0,t0,255
  li t1,1
  bne t0,t1,device_error
  li a0,8
  call sfdp
  li t0,0xff00ff
  and t0,t0,a0
  li t1,0x010000
  bne t0,t1,device_error
  srli t0,a0,24
  li t1,11
  bltu t0,t1,device_error
  li a0,12
  call sfdp
  srli t0,a0,24
  li t1,255
  bne t0,t1,device_error
  slli t3,a0,8
  srli t3,t3,8
  li t0,0xffffd4
  bgtu t3,t0,device_error
  mv a0,t3
  call sfdp
  li t0,0x6ff01                # require three-byte addressing, 4K erase 20h
  and t0,t0,a0
  li t1,0x2001
  bne t0,t1,device_error
  addi a0,t3,4
  call sfdp
  slli t0,tp,3
  addi t0,t0,-1
  bne a0,t0,device_error
  addi a0,t3,40
  call sfdp
  andi t0,a0,240
  li t1,128
  bne t0,t1,device_error
  li t0,0x40001004
  sw t0,0x48(s1)
  li t0,1
  sw t0,0x50(s1)
  li a0,16
  li a1,0x48                    # H: request manifest
  call arm
  call wait_rx
  li a0,12
  call checksum
  lw t0,12(s5)
  bne a0,t0,protocol_error
  lw t0,0(s5)
  li t1,0x31534c46              # FLS1
  bne t0,t1,protocol_error
  lw s6,4(s5)                   # exact byte length
  lw s7,8(s5)                   # image CRC
  li t0,4
  bltu s6,t0,protocol_error
  bgtu s6,tp,protocol_error
  li s8,0                       # expected offset
  li s11,0x46534c48
  li a1,0x47                    # G: grant first page
request:
  li a0,264
  call arm
page:
  call wait_rx
  li a0,260                     # offset + 256 bytes, last page padded FF
  call checksum
  lw t0,260(s5)
  bne a0,t0,retry
  lw t0,0(s5)
  bne t0,s8,protocol_error
  mv s9,s5                      # validated buffer remains private to CPU
  sub s10,s6,s8
  li t0,256
  bleu s10,t0,1f
  mv s10,t0
1:add t0,s8,s10
  beq t0,s6,program
  xori s5,s5,512                # prefetch while programming the current page
  li a0,264
  li a1,0x47
  call arm
program:
  sw s8,4(s3)
  slli t0,s8,20
  bnez t0,fill
  sw s11,0(s3)
  li a0,0x20
  call command
fill:
  # Keep the reset instruction erased until the rest passes readback CRC.
  bnez s8,normal_page
  lw gp,4(s9)
  li t0,4
  beq s10,t0,advance
  sw t0,4(s3)
  addi t1,s10,-4
  sw t1,8(s3)
  j fill_words
normal_page:
  sw s10,8(s3)
  li t0,0
fill_words:
1:add t1,s9,t0
  lw t2,4(t1)
  sw t2,12(s3)
  addi t0,t0,4
  bltu t0,s10,1b
  sw s11,0(s3)
  li a0,2
  call command
advance:
  add s8,s8,s10
  bltu s8,s6,page

  # Independent full-array readback, including the ROM-shadowed first page.
  sw zero,4(s2)
  li s8,0
verify:
  slli t0,s8,20
  bnez t0,1f
  li a0,0x56                    # V: one progress byte per sector
  call send
1:sw s8,4(s3)
  li a0,3
  call command
  lw t0,16(s3)
  bnez s8,body
  li t1,-1
  bne t0,t1,verify_error
  mv t0,gp
body:
  sub t1,s6,s8
  li t2,4
  bltu t1,t2,tail_bytes
  sw t0,0(s2)
  addi s8,s8,4
  bltu s8,s6,verify
  j verified
tail_bytes:
  sb t0,0(s2)
  srli t0,t0,8
  addi t1,t1,-1
  bnez t1,tail_bytes
verified:
  lw t0,0(s2)
  bne t0,s7,verify_error
  sw zero,4(s3)
  li t0,4
  sw t0,8(s3)
  sw gp,12(s3)
  sw s11,0(s3)
  li a0,2
  call command
  li a0,3
  call command
  lw t0,16(s3)
  bne t0,gp,verify_error
  li a0,6
  j finish
retry:
  li a1,0x52                    # R: retransmit same offset, no write issued
  j request

# Start a bounded one-shot RX. Only grant after DMA is live.
arm:
  li t0,15
  sw t0,4(s1)
  sw s5,0x4c(s1)
  sw a0,0x44(s1)
  li t0,0x81
  sw t0,0x40(s1)
  mv a0,a1
  j send
wait_rx:
  lw t2,0(s4)
1:lw t0,0(s1)
  andi t1,t0,12
  bnez t1,comm_error
  andi t0,t0,1
  bnez t0,2f
  lw t0,0(s4)
  sub t0,t0,t2
  li t1,3000000
  bltu t0,t1,1b
  j comm_error
2:lw t0,8(s0)
  andi t0,t0,4
  bnez t0,comm_error
  ret
checksum:
  sw zero,4(s2)
  li t0,0
1:add t1,s5,t0
  lw t2,0(t1)
  sw t2,0(s2)
  addi t0,t0,4
  bltu t0,a0,1b
  lw a0,0(s2)
  ret
sfdp:
  mv t4,ra
  sw a0,4(s3)
  li a0,0x5a
  call command
  lw a0,16(s3)
  jr t4
command:
  sw a0,20(s3)
1:lw t0,0(s3)
  andi t1,t0,1
  bnez t1,1b
  andi t0,t0,30
  li t1,2
  bne t0,t1,flash_error
  ret
recv:
  lw t2,0(s4)
1:lw t0,8(s0)
  andi t1,t0,4
  bnez t1,comm_error
  andi t1,t0,2
  bnez t1,2f
  lw t0,0(s4)
  sub t0,t0,t2
  li t1,5000000
  bltu t0,t1,1b
  j comm_error
2:lw a0,4(s0)
  ret
send:
  sw a0,4(s0)
1:lw t0,8(s0)
  andi t0,t0,1
  beqz t0,1b
  ret
protocol_error: li a0,0xe1
  j finish
device_error: li a0,0xe2
  j finish
comm_error: li a0,0xe3
  j finish
flash_error: li a0,0xe4
  j finish
verify_error: li a0,0xe5
finish:
  sw zero,0x40(s1)
  call send
  j .

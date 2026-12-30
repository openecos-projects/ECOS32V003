# Run after extended.S, global interrupts initially masked. Low priority GTIM
# enters first. UART TX-ready preempts it after raising the priority ceiling.
  li a5,0xe1000000
  li a6,0xe1002000
  li a7,0xe1200004
  # Extended MMIO page, legacy RCC isolation and grouped IRQs 25..28.
  li a0,0x40010000
  li a1,0x4000d000
  check s10,0x5c,0x7ff
  put s10,0x48,16
  check s10,0,239
  put s10,4,16
  check s10,0x40,0x7ff
  check a0,0,0
  .irp id,25,26,27,28
    put a5,(4*\id),2
  .endr
  put a6,0,0x1e000000
  put a0,0,0x80010101
  put a0,8,0x80010100
  # Use a real event matrix output for group zero.
  put a1,0,35
  put a1,36,1
  check a0,4,0x80010101
  .irp id,25,26,27,28
    check a7,0,\id
  .endr
  put a0,4,-1
  .irp id,25,26,27,28
    put a7,0,\id
  .endr
  check a7,0,0
  put a0,0,0
  put a1,0,0
  put a1,32,31
  put a6,0,0
.ifdef DMA_TEST
  # Legacy configuration retains the five-bit selector. Check capability
  # before using an extended request number on a future expanded part.
  li a0,0x40002000
  check a0,24,0x2008
  put a0,0x50,33
  check a0,0x50,1
  put s10,12,4
.endif
  put a5,12,2
  put a5,8,6
  put a6,0,12
  li a3,0
  la t0,nested_irq
  csrw mtvec,t0
  li t0,0x800
  csrw mie,t0
  put s2,12,1
  put s2,20,1
  csrsi mstatus,8
1:beqz a3,1b
  csrci mstatus,8
  csrw mie,zero
  li t0,3
  bne a3,t0,failed
  check a7,0,0
  put a6,0,0
  put s10,12,16
  j nested_done
.balign 4
nested_irq:
  csrr t3,mcause
  li t4,0x8000000b
  bne t3,t4,failed
  bnez a3,nested_uart
  check a7,0,3
  csrr a1,mepc
  csrr a2,mstatus
  put a7,-4,2
  li a3,1
  put s4,12,2
  csrsi mstatus,8
  li t5,1
1:beq a3,t5,1b
  csrci mstatus,8
  li t5,2
  bne a3,t5,failed
  put s2,16,0
  put s2,12,0
  put a7,0,3
  put a7,-4,0
  csrw mepc,a1
  csrw mstatus,a2
  li a3,3
  mret
nested_uart:
  check a7,0,2
  put s4,12,0
  put a7,0,2
  li a3,2
  mret
nested_done:
.ifdef DMA_TEST
  # Eight simultaneous software requests. Check data, TC and PLIC ID per channel.
  li a0,0x40002000
  li a1,0x10002000
  put a0,4,-1
  .irp ch,0,1,2,3,4,5,6,7
    put a5,(40+4*\ch),3
    put s3,(0x180+4*\ch),(0x51230000+\ch)
    put a0,(0x48+32*\ch),(0x10000180+4*\ch)
    put a0,(0x4c+32*\ch),(0x10002180+4*\ch)
    put a0,(0x50+32*\ch),31
    put a0,(0x44+32*\ch),1
    put a0,(0x40+32*\ch),0xa03
  .endr
  put a6,0,0x3fc00
  put a0,20,255
  li t2,0x11111111
1:lw t1,0(a0)
  bne t1,t2,1b
  .irp ch,0,1,2,3,4,5,6,7
    check a1,(0x180+4*\ch),(0x51230000+\ch)
    check a7,0,(10+\ch)
    put a0,4,(1<<(4*\ch))
    put a7,0,(10+\ch)
  .endr
  check a7,0,0
  put a6,0,0
  put s10,12,4
  # GTIM update -> ATIM external clock / 2 -> event 21 -> DMA. The CPU
  # only polls progress. 32 words must arrive in order without overflow.
  li a2,0x4000d000
  put a2,12,34
  put s2,44,63
  put s2,4,32
  put s0,44,1
  put s0,4,32
  put s0,8,7
  put s0,0,1
  li t0,32
  addi t1,s3,0x200
1:sw t0,0(t1)
  addi t1,t1,4
  addi t0,t0,-1
  bnez t0,1b
  put a0,0x48,0x10000200
  put a0,0x4c,0x10002200
  put a0,0x50,21
  put a0,0x44,32
  put a0,0x40,0xac1
  put s3,0,55
  put s2,0,1
1:lw t1,0(a0)
  andi t2,t1,13
  beqz t2,1b
  put s2,0,0
  put s0,0,0
  check a0,0,3
  check a0,0x44,0
  check a2,32,8
  li t0,32
  addi t1,a1,0x200
1:lw t2,0(t1)
  bne t2,t0,failed
  addi t1,t1,4
  addi t0,t0,-1
  bnez t0,1b
  put s3,0,56
  put a2,12,0
  put a2,32,31
  put s10,12,0x94
  check s10,16,0
.endif

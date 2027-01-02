# Enter after RCC software reboot. CAUSE bits accumulate until explicitly cleared.
  li s11,0x4000a000
  check s11,0,0x57440100
  check s11,12,0
  lw t0,20(s10)
  andi t0,t0,4
  bnez t0,wd_reboot
  check s10,20,9
  check s4,0,0
  check s3,0,40
  # Reject a DMA write of the feed key before it can enter MMIO.
  li a0,0x40002000
  put s3,64,0x57570002
  put a0,0x48,0x4000a000
  put a0,0x4c,0x10000040
  put a0,0x44,1
  put a0,0x40,0xa11
wd_dma:
  lw t0,0x54(a0)
  andi t0,t0,3
  bnez t0,wd_dma
  check a0,0x58,3
  li a5,0xe1000000
  li a6,0xe1002000
  li a7,0xe1200004
  put a5,72,4
  put a6,0,0x40000
  la t0,wd_handler
  csrw mtvec,t0
  li t0,0x800
  csrw mie,t0
  csrsi mstatus,8
  put s3,0,49
  put s11,4,0x01000100
  put s11,8,0x10080
  put s11,0,0x57570001
wd_spin:
  j wd_spin
.balign 4
wd_handler:
  csrr t1,mcause
  li t2,0x8000000b
  bne t1,t2,failed
  check a7,0,18
  lw t1,12(s11)
  andi t1,t1,7
  li t2,7
  bne t1,t2,failed
  put s11,0,0x57570002
  put a7,0,18
  lw t1,12(s11)
  andi t1,t1,7
  li t2,5
  bne t1,t2,failed
  li a0,0x40000000
  put a0,0,1
  put a0,8,1
  put s3,0,50
.ifdef STALL_B
  sw zero,0(a0)  # commit the write, then suppress its response until reset
.else
  lw t1,0(a0)  # bench suppresses the GPIO read response until watchdog reset
.endif
  j failed
wd_reboot:
  check s10,20,13
  lw t0,0(s3)
  li t1,51
  beq t0,t1,wd_done
  check s3,0,50
  put s3,0,51
  put s11,4,0x00010100
  put s11,0,0x57570001
  put s11,0,0x57570002  # far too early, reset before the timeout
  j failed
wd_done:

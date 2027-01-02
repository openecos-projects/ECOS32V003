# Included by Soc/test/atim.S after the timer IRQ regression. s3=SRAM, s0=ATIM.
.macro setup n,src,dst,count,mux,ctrl
  put s6,(0x48+32*\n),\src
  put s6,(0x4c+32*\n),\dst
  put s6,(0x44+32*\n),\count
  put s6,(0x50+32*\n),\mux
  put s6,(0x40+32*\n),\ctrl
.endm
.macro wait_dma n
6:lw t1,(0x54+32*\n)(s6)
  andi t1,t1,3
  bnez t1,6b
  check s6,(0x58+32*\n),0
  check s6,(0x44+32*\n),0
.endm
  put s0,12,0
  li s6,0x40002000
  li s7,0x10002000
  li s8,0x40005000
  check s6,28,0x444d0100
  put s3,0,11
  put s3,64,0x12345678
  put s3,68,0xaa55ff00
  put s3,72,0xdeadbeef
  put s3,76,0x43210fed
  la t0,dma_isr
  csrw mtvec,t0
  # Copy four words, interrupt on TC. Both source and destination increment.
  setup 0,0x10000040,0x10002000,4,0,0xac3
7:lw t0,4(s3)
  beq t0,s5,7b
  check s3,4,6
  wait_dma 0
  check s7,0,0x12345678
  check s7,4,0xaa55ff00
  check s7,8,0xdeadbeef
  check s7,12,0x43210fed
  # GPIO10 routes UART TX back to RX via the simulation board.
  put s3,0,12
  put s1,40,16
  put s1,368,10
  put s4,0,15
  setup 1,0x40001004,0x10002020,16,1,0x81
  # A pending DMA channel protects both the engine and its peripheral from reset.
  put s10,12,6
  check s10,16,6
  put s10,16,6
  put s10,8,6
  check s10,36,255
  put s10,4,6
  setup 2,0x40001004,0x10000040,16,2,0x91
  wait_dma 1
  wait_dma 2
  check s7,32,0x12345678
  check s7,36,0xaa55ff00
  check s7,40,0xdeadbeef
  check s7,44,0x43210fed
  # Master SPI internal loopback. RX must consume the previous frame before TX reloads.
  put s3,0,13
  put s8,0,3
  setup 3,0x40005008,0x10002040,16,3,0x81
  setup 4,0x40005008,0x10000040,16,4,0x4091
  wait_dma 3
  wait_dma 4
  check s7,64,0x12345678
  check s7,68,0xaa55ff00
  check s7,72,0xdeadbeef
  check s7,76,0x43210fed
  # Mode 3, LSB first, 16-bit DMA, queued master, continuous automatic CS.
  # Use a separate destination so a dropped burst cannot pass on stale bytes.
  put s8,0,0x410fa
  put s8,4,2
  setup 3,0x40005008,0x10002080,8,3,0x581
  setup 4,0x40005008,0x10000040,8,4,0x4591
  wait_dma 3
  wait_dma 4
  check s7,128,0x12345678
  check s7,132,0xaa55ff00
  check s7,136,0xdeadbeef
  check s7,140,0x43210fed
  check s8,28,0x40
  check s8,12,2
  put s8,0,3
  put s8,4,0
  # A single ATIM update writes CCR1..3 via DMAR. Reset DCR's shared index first.
  put s3,0,14
  put s0,24,0
  put s0,28,0
  put s0,72,0x20d
  put s0,12,256
  setup 5,0x4000804c,0x10000040,3,0x20d,0xa91
  put s0,20,1
  wait_dma 5
  check s0,52,0x12345678
  check s0,56,0xaa55ff00
  check s0,60,0xdeadbeef
  put s0,12,0
  # GTIM update samples a fixed register into RAM.
  put s2,52,0xa5f01234
  put s2,12,256
  setup 6,0x40004034,0x10002060,1,7,0xa01
  put s2,20,1
  wait_dma 6
  check s7,96,0xa5f01234
  # Flash XIP and CPU instruction fetch share the same target.
  setup 7,0x20000000,0x10002064,1,0,0xa01
  wait_dma 7
  li t0,0x20000000
  lw t1,0(t0)
  lw t2,100(s7)
  bne t1,t2,failed
  # I2C slave at address 0x32. External master drives GPIO14=SCL and GPIO15=SDA.
  li s9,0x40006000
  put s1,56,26
  put s1,60,27
  put s1,360,14
  put s1,364,15
  put s9,36,0x65
  put s9,0,5
  put s7,112,0
  setup 0,0x40006014,0x10002070,2,5,0x81
  setup 1,0x40006008,0x10000040,2,6,0x91
  put s3,0,15
  wait_dma 0
  check s7,112,0x3ca5
  wait_dma 1
  # Wait for the slave STOP before handing both lines to the local master.
1:lw t0,16(s9)
  andi t0,t0,0x200
  bnez t0,1b
  put s9,0,0
  put s9,16,4
  put s9,4,20
  put s9,0,9
  put s3,0,54
  put s9,12,1
  put s9,8,0xa0
  put s9,12,2
1:lw t0,16(s9)
  andi t0,t0,1
  bnez t0,1b
  setup 1,0x40006008,0x10000040,2,6,0x91
  put s9,40,2
  wait_dma 1
  put s9,12,1
  put s9,8,0xa1
  put s9,12,2
1:lw t0,16(s9)
  andi t0,t0,1
  bnez t0,1b
  put s7,116,0
  setup 0,0x40006014,0x10002074,2,5,0x81
  put s9,40,0x30002
  wait_dma 0
  check s7,116,0x69c3
1:lw t0,16(s9)
  andi t1,t0,4
  bnez t1,failed
  andi t0,t0,1
  bnez t0,1b
  # Run a 64-word cross-bank copy alongside the CPU. Timer-free polling checks completion.
  li t0,0x10000100
  li t1,64
8:sw t1,0(t0)
  addi t0,t0,4
  addi t1,t1,-1
  bnez t1,8b
  # Same SRAM banks, disjoint words. The Darch reservation is CPU-local.
  addi a0,s3,768
  addi a1,s7,768
  put a0,0,21
  put a1,0,29
  put s3,0,16
  setup 7,0x10000100,0x10002100,64,0,0xac1
  li t0,4
  amoadd.w.aqrl t1,t0,(a0)
  li t2,21
  bne t1,t2,failed
  lr.w.aq t1,(a1)
  addi t1,t1,1
  sc.w.rl t2,t1,(a1)
  bnez t2,failed
  wait_dma 7
  check a0,0,25
  check a1,0,30
  li t0,0x10002100
  li t2,64
9:lw t1,0(t0)
  bne t1,t2,failed
  addi t0,t0,4
  addi t2,t2,-1
  bnez t2,9b
  put s6,4,-1
  check s6,0,0
  # Previously RX failed at item 2, then TX sent 14 extra frames and reported TC.
  put s3,0,17
  setup 3,0x40005008,0x10004fff,16,3,0x81
  setup 4,0x40005008,0x10000040,16,4,0x4091
10:lw t1,12(s6)
  bnez t1,10b
  check s6,0xb8,3
  check s6,0xd8,6
  check s6,0xa4,15
  check s6,0xc4,14
  check s6,0,0x44000
  # DMA idle is not wire idle. Drain the master before clearing DATA and W1C flags.
12:lw t1,12(s8)
  andi t1,t1,1
  bnez t1,12b
  lw t1,8(s8)
  put s8,12,0x36
  put s6,4,-1
  # Recover and run a fresh pair to completion.
  setup 3,0x40005008,0x10002040,4,3,0x81
  setup 4,0x40005008,0x10000040,4,4,0x4091
  wait_dma 3
  wait_dma 4
  check s7,64,0x12345678
  put s6,4,-1
  # Overdrive ATIM CH1. The batch must fail even if an AXI read is outstanding.
  put s0,0,0
  put s0,4,0
  put s0,44,65535
  put s0,24,1
  put s0,32,1
  put s0,20,1
  put s0,16,0
  put s0,12,512
  setup 0,0x40008034,0x10002000,4,14,0xa81
  put s0,0,1
  put s3,0,18
11:lw t1,12(s6)
  bnez t1,11b
  check s6,0x58,7
  check s6,0,4
  lw t1,16(s0)
  andi t1,t1,512
  beqz t1,failed
  put s0,0,0
  put s0,12,0
  put s6,4,-1
  put s3,0,19
  j dma_finished
dma_isr:
  csrr t3,mcause
  li t4,0x8000000b
  bne t3,t4,failed
  lw t3,0(a7)
  li t4,10
  bne t3,t4,failed
  lw t3,0(s6)
  li t4,3
  bne t3,t4,failed
  sw t4,4(s6)
  li t4,10
  sw t4,0(a7)
  lw t3,4(s3)
  addi t3,t3,1
  sw t3,4(s3)
  mret
dma_finished:
  # GTIM CC1 via GPIO12. The MMIO AR slice adds one cycle to the snapshot.
  # Stages 44..46 always mean early, coincident, late relative to that read.
  .ifndef MMIO_SLICE
    .set MMIO_SLICE,0
  .endif
  put s1,324,12
  put s2,0,0
  put s2,8,0
  put s2,44,65535
  put s2,24,1
  put s2,32,1
  put s2,12,512
  .irp gap,4,5,6
    put s2,20,1
    put s2,16,0
    put s6,4,-1
    setup 0,0x40004034,0x10002000,2,8,0xa81
    .if \gap == 5
      setup 1,0x40004034,0x10002008,2,8,0xa81
      check s6,0x78,1
      check s6,12,1
      check s6,0,0x40
      put s6,4,0x40
    .endif
    put s2,0,1
    put s3,0,(40+\gap)
13: lw t1,12(s6)
    bnez t1,13b
    put s2,0,0
    lw t1,16(s2)
    andi t1,t1,512
    .if \gap == 4
      beqz t1,failed
      check s6,0x58,7
      check s6,0,4
    .else
      bnez t1,failed
      check s6,0x58,0
      check s6,0,3
      lw t1,0(s7)
      lw t2,4(s7)
      addi t1,t1,(\gap+MMIO_SLICE)
      bne t1,t2,failed
    .endif
  .endr
  put s2,12,0
  put s3,0,47
  # Adversarial restart: deliberately read DATA too early. The aborted frame must
  # still finish on the wire, but it must never satisfy the next RX request.
  put s6,4,-1
  put s8,4,200
  put s3,64,0x2211
  put s7,0,0
  setup 0,0x40005008,0x10002000,2,3,0x81
  setup 1,0x40005008,0x10000040,2,4,0x4091
14:lw t1,0x64(s6)
  li t2,1
  bne t1,t2,14b
  put s6,0x40,0
15:lw t1,12(s6)
  bnez t1,15b
  check s6,0x78,6
  lw t1,12(s8)
  andi t1,t1,1
  beqz t1,failed
  lw t1,8(s8)
  put s6,4,-1
  put s3,64,0xbbaa
  setup 0,0x40005008,0x10002000,2,3,0x81
  setup 1,0x40005008,0x10000040,2,4,0x4091
  wait_dma 0
  wait_dma 1
  check s7,0,0xbbaa
  check s6,0,0x33
  put s3,0,48

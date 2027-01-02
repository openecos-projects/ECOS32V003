# DMA_TEST, after system.S. Keep MIE masked and poll the PLIC claim port.
  put s3,0,61
  li a0,0x40020000             # USART2
  li a1,0x40021000             # USART3
  li a2,0x40022000             # SPI2
  li a3,0x40023000             # I2C2
  li a4,0x40002000             # DMA
  li a5,0xe1000000
  li a6,0xe1002000
  li a7,0xe1200004
  li s5,0x40024000             # GTIM2
  li s6,0x40025000             # GTIM3
  li s7,0x40005000             # SPI1
  li s8,0x40006000             # I2C1
  lw s9,0x40(s10)
  put s10,0x44,0x1f87e
  check a4,24,0x4008
  .irp id,19,20,21,22,23,24
    put a5,(4*\id),3
  .endr
  put a6,0,0x1f80000

  # PWM1, ARR=15 and PSC=0/1/2. Clear the preload UG before enabling UIE.
  put s1,76,17
  put s1,80,69
  put s1,84,74
  put s5,40,1
  put s6,40,2
  .irp tim,s2,s5,s6
    put \tim,44,15
    put \tim,52,8
    put \tim,24,0x60
    put \tim,20,1
    sw zero,16(\tim)
    put \tim,32,1
    put \tim,0,1
  .endr
  put s5,12,1
  put s6,12,1

  # TX and RX share GPIO16/17/18. Input encoding skips legacy disconnect 16.
  put s1,64,16
  put s1,68,79
  put s1,72,84
  put s1,368,17
  put s1,576,18
  put s1,596,19
  put s4,0,63
  put a0,0,79
  put a1,0,95
  put a0,12,1
  put a1,12,1

  # SCK, CS0_n pairs on GPIO22..25. Mode 0 MSB first / mode 3 LSB first.
  put s1,88,22
  put s1,92,23
  put s1,96,89
  put s1,100,90
  put s7,0,0x42
  put a2,0,0x7a
  put s7,4,31
  put a2,4,39
  put a2,20,2

  # Open-drain pin feedback on GPIO26..29. Internal ACK, PEC samples real SDA.
  put s1,104,26
  put s1,108,27
  put s1,112,96
  put s1,116,97
  put s1,360,27
  put s1,364,28
  put s1,640,29
  put s1,644,30
  put s8,4,19
  put a3,4,23
  put s8,0,35
  put a3,0,35
  put s8,8,1
  put a3,8,2
  put s8,12,1
  put a3,12,1
  .irp bus,s8,a3
1:lw t0,16(\bus)
  andi t0,t0,1
  bnez t0,1b
  put \bus,16,2
  .endr
  put a3,28,2

  li t3,0x55
  li t4,0x33
  li t5,0x0f
  li t6,2
  put s3,0,62
  sw t3,4(s4)
  sw t4,4(a0)
  sw t5,4(a1)
  sw t4,8(s7)
  sw t3,8(a2)
  sw t6,12(s8)
  sw t6,12(a3)
  .irp port,s4,a0,a1
1:lw t0,8(\port)
  andi t0,t0,1
  beqz t0,1b
  check \port,8,0x81b
  .endr
  .irp port,s7,a2
1:lw t0,12(\port)
  andi t0,t0,1
  bnez t0,1b
  check \port,12,6
  .endr
  .irp bus,s8,a3
1:lw t0,16(\bus)
  andi t0,t0,1
  bnez t0,1b
  check \bus,32,2
  .endr
  check s8,44,7
  check a3,44,14
  put s3,0,63
  put s8,12,16
  put a3,12,16
  .irp id,19,20,21,22,23,24
    check a7,0,\id
  .endr
  check s4,4,0x55
  check a1,4,0x0f
  check s7,8,0x33
  check a2,8,0x55
  check s8,16,0xc2
  check a3,16,0xc2

  # Drain USART2 RX via CH0 request 32 after claiming its level interrupt.
  lw s11,0x180(s3)
  sw zero,0x180(s3)
  put a4,0x48,0x40020004
  put a4,0x4c,0x10000180
  put a4,0x50,32
  put a4,0x44,1
  put a4,0x40,1
1:lw t0,0(a4)
  beqz t0,1b
  check a4,0,1
  check a4,0x44,0
  check s3,0x180,0x33
  check a0,8,0x809
  sw s11,0x180(s3)

  # Each reset must leave the other I2C instance intact.
  put s10,0x4c,0x4000
  check a3,0,1
  check a3,4,0
  check s8,44,7
  put a3,4,37
  put s10,0x4c,64
  check s8,0,1
  check s8,4,0
  check a3,4,37
  # Drop all sources before completion. Reset the MUX back to GPIO routes.
  put s10,0x4c,0x1f87e
  check s10,0x50,0
  .irp id,19,20,21,22,23,24
    put a7,0,\id
  .endr
  check a7,0,0
  sw zero,0(a6)
  .irp id,19,20,21,22,23,24
    sw zero,(4*\id)(a5)
  .endr
  sw s9,0x40(s10)
  put s3,0,64

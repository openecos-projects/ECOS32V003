# GPIO13 rise starts two one-shot timers. Each TRGO update releases a DMA copy.
  li a0,0x4000d000
  li a1,0x40002000
  li a2,0x10002000
  check a0,40,0x45560100
  check a0,32,0
  # A pulse to a stopped destination is observable but must not be replayed.
  put s2,44,127
  put s2,8,0x17
  put s2,0,1
  put a0,0,35
  put s10,8,16
  check s10,36,239
  put a0,36,1
  check a0,32,1
  put s10,4,16
  check s2,36,0
  put a0,36,1
  check s2,36,1
  put s10,12,16
  put a0,32,1
  put s3,64,0x55aa1234
  put s3,68,0x1122abcd
  put a2,0,0
  put a2,4,0
  put s2,44,15
  put s0,44,31
  .irp timer,s2,s0
    put \timer,0,8
    put \timer,4,0x20
    put \timer,8,0x16
  .endr
  put a0,0,14
  put a0,4,14
  put a0,8,33
  put a0,12,34
  put a0,16,33
  put a1,0x48,0x10000040
  put a1,0x4c,0x10002000
  put a1,0x50,20
  put a1,0x44,1
  put a1,0x40,0xa01
  put a1,0x68,0x10000044
  put a1,0x6c,0x10002004
  put a1,0x70,21
  put a1,0x64,1
  put a1,0x60,0xa01
  check a0,32,0
  put s3,0,52
  .rept 32
    nop
  .endr
  check a2,0,0x55aa1234
  check a2,4,0x1122abcd
  check a0,32,31
  check a1,0x58,0
  check a1,0x78,0
  check a1,0x44,0
  check a1,0x64,0
  put s3,0,53
  .irp offset,0,4,8,12,16
    put a0,\offset,0
  .endr
  put a0,32,31
  check a0,32,0
  put s10,12,0x94
  check s10,16,0

# CPU-visible RCC contract. Cold start once, then software restart on the default Soc.
  li s10,0x40009000
  check s10,44,0x52430100
  check s10,0,255
.ifdef DMA_TEST
  lw t0,20(s10)
  andi t0,t0,8
  bnez t0,rcc_warm
  check s10,20,1
  put s4,0,123
  put s3,0,40
  put s10,24,0x52535401
  j failed
rcc_warm:
  check s10,20,9
  check s4,0,0
  check s3,0,40
.else
  check s10,20,1
.endif
  put s10,20,1
  check s10,20,0
  # Freeze a running timer. Verify the clock stops at the pad-level bench.
  put s0,0,1
  put s10,8,128
  check s10,36,127
  put s3,0,41
  .rept 16
    nop
  .endr
  put s10,4,128
  put s3,0,42
  put s0,0,0
  # A disabled leaf wakes on demand and returns to idle. Other leaves retain state.
  put s4,0,77
  put s10,8,2
  check s4,0,77
  put s4,0,99
  check s4,0,99
  check s10,36,253
  put s10,12,128
  check s0,36,0
  check s4,0,99
  put s10,12,2
  check s4,0,0
  put s10,4,2
  check s10,0,255
  check s10,16,0

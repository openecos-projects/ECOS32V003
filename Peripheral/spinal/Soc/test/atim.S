# RV32IA XIP integration program. SRAM[0] reports progress, SRAM[1] counts IRQs.
.option norvc
.section .text
.global _start
.macro put base, offset, value
  li t0, \value
  sw t0, \offset(\base)
.endm
.macro check base, offset, value
  lw t1, \offset(\base)
  li t2, \value
  bne t1, t2, failed
.endm
# Stage 2x: ATIM -> GTIM; 3x: GTIM -> ATIM. The bench counts TRGO independently.
.macro cascade master, slave, stage, arr, mms, sms, msm=0
  put \master,8,\msm
  put \master,24,0x40
  put \master,44,\arr
  put \master,36,0
  put \master,4,(\mms << 4)
  put \slave,44,10000
  put \slave,36,0
  put \slave,8,(\sms | \msm)
  put \slave,0,1
  put s3,0,\stage
  .if \mms == 4
    put \master,24,0x50
  .else
    put \master,0,0x61
  .endif
  .rept 16
    nop
  .endr
  put \master,0,0
  put \master,24,0x40
  put \slave,0,0
  lw t1,36(\slave)
  sw t1,16(s3)
  put s3,0,0
.endm
.macro cascade_suite master, slave, stage
  cascade \master,\slave,\stage,1,2,7
  cascade \master,\slave,(\stage+1),2,2,7,0x80
  cascade \master,\slave,(\stage+2),1,1,7
  cascade \master,\slave,(\stage+3),1,1,5
  cascade \master,\slave,(\stage+4),1,4,7
.endm
_start:
  li s0, 0x40008000
  li s1, 0x40003000
  li s2, 0x40004000
  li s3, 0x10000000
  li s4, 0x40001000
  .include "rcc.S"
  .include "crc.S"
.ifdef DMA_TEST
  .include "event.S"
.endif
  .include "extended.S"
  .include "system.S"
  .include "gpio40.S"
  .include "sys.S"
  # Match SYSINFO to the core and exercise RV32A across the two SRAM banks.
  # Only the CPU owns these words. No DMA snooping is assumed.
  csrr t0,misa
  lw t1,20(a1)
  bne t0,t1,failed
  li a0,0x10001ffc
  addi a1,a0,4
  put a0,0,7
  put a1,0,11
  li t0,5
  amoadd.w.aqrl t1,t0,(a0)
  li t2,7
  bne t1,t2,failed
  check a0,0,12
  lr.w.aq t1,(a1)
  addi t1,t1,1
  sc.w.rl t2,t1,(a1)
  bnez t2,failed
  check a1,0,12
  sc.w t2,zero,(a1)
  beqz t2,failed
  check a1,0,12
  # A local subword store to the reserved word invalidates LR.W.
  lr.w t1,(a1)
  sb zero,0(a1)
  sc.w t2,t1,(a1)
  beqz t2,failed
  check a1,0,0
.ifdef DMA_TEST
  .include "multi.S"
.else
  .include "amo_vectors.S"
.endif
  put s3,0,1
  put s3,4,0
  # Local interrupts must reach the CPU independently of PLIC.
  li a4,0xe0001000
  li a5,0xe1000000
  li a6,0xe1002000
  li a7,0xe1200004
  check a6,0,0
  check a4,8,-1
  check a4,12,-1
  check a4,16,0
  li a3,0
  la t0,local_handler
  csrw mtvec,t0
  li t0,0x88
  csrw mie,t0
  csrsi mstatus,8
  put a4,16,1
1:beqz a3,1b
  check a4,16,0
  # RV32 high-low-high snapshot, then update MTIMECMP without a transient match.
2:lw t1,4(a4)
  lw t0,0(a4)
  lw t2,4(a4)
  bne t1,t2,2b
  addi t0,t0,12
  sltiu t2,t0,12
  add t1,t1,t2
  li t2,-1
  sw t2,8(a4)
  sw t1,12(a4)
  sw t0,8(a4)
  li t0,5
1:bne a3,t0,1b
  csrci mstatus,8
  csrw mie,zero
  check a4,12,-1
  j local_done
.balign 4
local_handler:
  csrr t3,mcause
  li t4,0x80000003
  bne t3,t4,local_timer
  bnez a3,failed
  sw zero,16(a4)
  li a3,1
  mret
local_timer:
  li t4,0x80000007
  bne t3,t4,failed
  beqz a3,failed
  li t4,4
  bgtu a3,t4,failed
  beq a3,t4,stop_tick
  # Rearm from the previous absolute deadline, avoiding ISR-latency drift.
  lw t5,8(a4)
  lw t6,12(a4)
  addi t5,t5,12
  sltiu t4,t5,12
  add t6,t6,t4
  li t4,-1
  sw t4,8(a4)
  sw t6,12(a4)
  sw t5,8(a4)
  addi a3,a3,1
  mret
stop_tick:
  li t4,-1
  sw t4,12(a4)
  li a3,5
  mret
local_done:
  .irp id,6,7,8,9,10
    put a5,(4*\id),3
  .endr
  put a6,0,0x7c0
  la t0,handler
  csrw mtvec,t0
  # Check both sides of the bank boundary and the final word.
  li t5,0x10002000
  li t6,0x10005000
  put t5,-4,0x11223344
  put t5,0,0x55667788
  put t6,-4,0xaabbccdd
  check t5,-4,0x11223344
  check t5,0,0x55667788
  check t6,-4,0xaabbccdd
  check s3,0,1
  check s0,44,-1
  put s0,36,0x12345678
  check s0,36,0x12345678
  put s2,36,73
  check s0,36,0x12345678
  check s2,36,73
  put s4,0,433
  check s4,0,433
  check s1,0,0
  check s1,368,16
  # Legacy slots 16, 28, 17 still select UART TX, RX and GTIM CH1.
  put s1,40,16
  put s1,368,11
  put s1,324,12
  put s3,0,10
  put s1,368,255
  put s1,324,255
  put s1,40,255
  check s1,368,16
  # Map CH1..4, CH1N..3N to pads 0..6, ETR/BKIN from pads 7/8.
  .irp i,0,1,2,3,4,5,6
    put s1,(4*\i),(33+\i)
    check s1,(4*\i),(33+\i)
  .endr
  put s1,416,7
  put s1,420,8
  check s1,420,8
  # Both disconnect encodings must leave pads 10 and 11 idle even while CH4 drives high.
  put s1,44,32
  check s1,44,32
  check s1,40,32
  put s0,24,0x5050
  put s0,28,0x5050
  put s0,32,0x1555
  put s0,80,3
  put s0,68,0xb000
  # MOE prevents gating an active power stage and resetting its pin routes.
  put s10,8,128
  check s10,36,255
  put s10,12,8
  check s10,16,8
  put s10,16,8
  put s10,4,128
  put s3,0,2
  put s0,24,0x4040
  put s0,28,0x4040
  put s3,0,3
  # Hardware PWM on CH1: ARR=31, CCR1=12, dead time=3.
  put s0,44,31
  put s0,52,12
  put s0,24,0x4060
  put s0,20,1
  put s0,0,1
  put s3,0,4
  li t0,128
1: addi t0,t0,-1
  bnez t0,1b
  put s0,0,0
  put s0,24,0x5050
  put s0,28,0x5050
  put s0,16,0
  put s0,12,128
  li t0,0x800
  csrw mie,t0
  csrsi mstatus,8
  put s3,0,5
2: lw t0,4(s3)
  beqz t0,2b
  check s3,4,1
  check s0,68,0x3000
  put s0,68,0xb000
  put s3,0,6
  put s10,12,128
  check s0,68,0
  check s0,32,0
  check s1,420,8
  put s3,0,43
  # Count externally supplied ETR edges, then capture CH1 on GPIO9.
  put s0,68,0
  put s0,32,0
  put s0,36,0
  put s0,8,0x4000
  put s0,0,1
  put s3,0,7
  li t0,64
3: addi t0,t0,-1
  bnez t0,3b
  put s0,0,0
  check s0,36,5
  put s1,388,9
  put s0,8,0
  put s0,24,1
  put s0,36,0x80000001
  put s0,32,1
  put s0,16,0
  put s3,0,8
  li t0,32
4: addi t0,t0,-1
  bnez t0,4b
  check s0,16,2
  check s0,52,0x80000001
  check s0,16,0
  # GTIM UG -> ATIM ITR0 and reverse, one event per write.
  put s0,32,0
  put s0,36,0
  put s0,8,7
  put s0,0,1
  put s2,20,1
  put s2,20,1
  check s0,36,2
  put s0,0,0
  put s0,8,0
  put s2,44,100
  put s2,36,0
  put s2,8,7
  put s2,0,1
  put s0,20,1
  put s0,20,1
  check s2,36,2
  put s2,0,0
  cascade_suite s0,s2,20
  cascade_suite s2,s0,30
  put s0,8,0
  put s2,4,0
  # Independently assert the three remaining interrupt groups.
  li s5,1
  .irp event,1,2,32,64
    put s0,16,0
    put s0,12,\event
    put s0,20,\event
5:  lw t0,4(s3)
    beq t0,s5,5b
    mv s5,t0
  .endr
  check s3,4,5
.ifdef DMA_TEST
  .include "dma.S"
.endif
  put s3,0,9
  j .
failed:
  sw t1,8(s3)
  sw t2,12(s3)
  put s3,0,-1
  j .
.balign 4
handler:
  csrr t3,mcause
  li t4,0x8000000b
  bne t3,t4,failed
  lw a1,0(a7)
  addi t3,a1,-6
  sltiu t3,t3,4
  beqz t3,failed
  lw t3,16(s0)
  lw t4,12(s0)
  and t3,t3,t4
  beqz t3,failed
  sw zero,16(s0)
  sw a1,0(a7)
  lw t3,4(s3)
  addi t3,t3,1
  sw t3,4(s3)
  mret

.option norvc
.global _start
_start:
    li t0, 0x40001000
    li t1, 'K'
    sw t1, 4(t0)        # UART data register, configured by the ROM
1:  j 1b

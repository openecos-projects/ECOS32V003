"""Emit deterministic RV32A XIP tests for the extra space in the two-host firmware."""
import random

MASK = 0xffffffff
SIGN = 0x80000000


def signed(x):
    return x if x < SIGN else x - (1 << 32)


operations = {
    'swap': lambda a, b: b,
    'add': lambda a, b: (a + b) & MASK,
    'xor': lambda a, b: a ^ b,
    'and': lambda a, b: a & b,
    'or': lambda a, b: a | b,
    'min': lambda a, b: min(a, b, key=signed),
    'max': lambda a, b: max(a, b, key=signed),
    'minu': min,
    'maxu': max,
}

# Alternate SRAM banks, away from the test master's background bursts. Compare
# both the destination register (old word) and the memory result for every AMO.
rng = random.Random(0xec0532)
for address in (0x10000300, 0x10002300):
    print(f'  li a0,{address:#x}')
    for order in ('', '.aq', '.rl', '.aqrl'):
        # Cover signed comparisons and wrapping addition within the 16 KiB image.
        edge = (MASK, 1) if order in ('.aq', '.rl') else (SIGN, SIGN-1)
        for name, operation in operations.items():
            for old, arg in (edge, (rng.getrandbits(32), rng.getrandbits(32))):
                print(f'  li t0,{old:#x}')
                print('  sw t0,0(a0)')
                print(f'  li t2,{arg:#x}')
                print(f'  amo{name}.w{order} t1,t2,(a0)')
                print('  bne t1,t0,failed')
                print(f'  check a0,0,{operation(old, arg):#x}')

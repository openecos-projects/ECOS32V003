"""Generate deterministic DR writes and incremental software reference results."""
import random
import zlib


def mpeg(crc, block):
    for byte in block:
        crc ^= byte << 24
        for _ in range(8):
            crc = ((crc << 1) ^ (0x04C11DB7 if crc >> 31 else 0)) & 0xFFFFFFFF
    return crc


assert mpeg(0xFFFFFFFF, b'123456789') == 0x0376E6E7
rng = random.Random(0xEC0532)
for mode in (0, 1):
    crc = 0xFFFFFFFF if mode else 0
    for i in range(1024):
        data, mask = rng.getrandbits(32), i % 16
        block = bytes(b for j, b in enumerate(data.to_bytes(4, 'little')) if mask & (1 << j))
        crc = mpeg(crc, block) if mode else zlib.crc32(block, crc)
        print(f'{data:08x}{mask:x}{crc:08x}')

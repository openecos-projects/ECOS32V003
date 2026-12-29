#!/usr/bin/env python3
"""ECOS32V003 UART SRAM loader. Requires pyserial only for physical transfers."""
import argparse
from pathlib import Path
import struct
import zlib


def header(image):
    if not 4 <= len(image) <= 20*1024:
        raise ValueError('SRAM image must contain 4..20480 bytes')
    return struct.pack('<4sII', b'ECOS', len(image), zlib.crc32(image))


def upload(port, image):
    packet = header(image)
    port.write(packet)
    reply = port.read(1)
    # The ROM may have emitted its ready byte before or after port open.
    if reply == b'R':
        reply = port.read(1)
    if reply != b'G':
        raise RuntimeError(f'header not accepted ({reply!r}), reset with BOOT0=1 and retry')
    port.write(image)
    port.flush()
    reply = port.read(1)
    if reply != b'\x06':
        raise RuntimeError(f'no CRC acknowledgement ({reply!r}), reset and retry')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('port')
    parser.add_argument('binary', type=Path, help='flat RV32 binary linked at 0x10000000')
    args = parser.parse_args()
    image = args.binary.read_bytes()
    try:
        header(image)
        import serial
        with serial.Serial(args.port, 115200, timeout=3, write_timeout=5) as port:
            upload(port, image)
    except (ImportError, ValueError, RuntimeError, OSError) as exc:
        parser.exit(1, f'{exc}\n')
    print(f'ROM accepted {len(image)} bytes, CRC32 {zlib.crc32(image):08x}')

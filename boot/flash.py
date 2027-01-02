#!/usr/bin/env python3
"""Upload a RAM-resident writer, then replace a sector-aligned NOR boot image."""
import argparse
from pathlib import Path
import struct
import time
import zlib

from upload import upload

LOADER = Path(__file__).resolve().parents[1] / 'Peripheral/spinal/target/loader/loader.bin'
ERRORS = {0xe1: 'bad command, manifest, image size or offset', 0xe2: 'unsupported JEDEC/SFDP profile, protected or busy NOR',
          0xe3: 'UART/DMA error or timeout', 0xe4: 'Flash command failed', 0xe5: 'image CRC or reset entry readback failed'}


def framed(data):
    return data + struct.pack('<I', zlib.crc32(data))


def manifest(image):
    if not 4 <= len(image) <= 1 << 24:
        raise ValueError('image must contain 4..16777216 bytes')
    return framed(struct.pack('<4sII', b'FLS1', len(image), zlib.crc32(image)))


def page(image, offset):
    if offset % 256 or not 0 <= offset < len(image):
        raise ValueError('invalid page offset')
    return framed(struct.pack('<I', offset) + image[offset:offset+256].ljust(256, b'\xff'))


def expect(port, choices):
    reply = port.read(1)
    if not reply:
        raise RuntimeError(f'timeout waiting for {choices!r}')
    if reply not in choices:
        raise RuntimeError(ERRORS.get(reply[0], f'unexpected response {reply!r}'))
    return reply


def program(port, image, loader, rate=None, progress=None):
    info = manifest(image)
    if rate not in (None, 1, 5, 10):
        raise ValueError('rate must be 1, 5 or 10 Mbaud')
    if not 4 <= len(loader) <= 8192:
        raise ValueError('invalid loader size')
    upload(port, loader)
    expect(port, b'F')
    maximum = expect(port, b'\x05\x0a')[0]
    speed = maximum if rate is None else rate
    if speed > maximum:
        raise ValueError(f'target supports at most {maximum} Mbaud')
    port.write(bytes([speed]))
    expect(port, b'S')
    port.flush()
    time.sleep(0.01)  # allow old-rate stop bit and CLKDIV update to finish
    port.baudrate = speed * 1000000
    port.write(b'U')
    expect(port, b'H')
    port.write(info)
    expect(port, b'G')
    for off in range(0, len(image), 256):
        frame = page(image, off)
        port.write(frame)
        # A grant for page N+1 can precede programming of page N. Save the
        # next token here so retries never advance the offset speculatively.
        following = b'G' if off+256 < len(image) else b'V'
        for attempt in range(4):
            token = expect(port, following+b'R')
            if token != b'R':
                break
            if attempt == 3:
                raise RuntimeError(f'repeated CRC failure at offset {off:#x}')
            port.write(frame)
        if progress:
            progress(min(off+256, len(image)), len(image))
    for _ in range(4096, len(image), 4096):
        expect(port, b'V')
    expect(port, b'\x06')
    return speed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('port')
    parser.add_argument('binary', type=Path, help='flat image linked at 0x20000000')
    parser.add_argument('--mbps', type=int, choices=(1,5,10), help='default: fastest advertised rate')
    parser.add_argument('--erase', required=True, action='store_true',
                        help='erase all covered 4 KiB sectors, including the tail of the last sector')
    args = parser.parse_args()
    try:
        import serial
        image = args.binary.read_bytes()
        manifest(image)
        loader = LOADER.read_bytes()
        print(f'Will replace {len(image)} bytes, erasing [0, {(len(image)+4095)//4096*4096:#x})')
        with serial.Serial(args.port,115200,timeout=4,write_timeout=4) as port:
            speed = program(port,image,loader,args.mbps,
                            lambda n,total: print(f'\rTransferred {n}/{total}',end='',flush=True) if n==total or n%16384==0 else None)
        print(f'\nVerified CRC32 {zlib.crc32(image):08x}, {speed} Mbaud. Set BOOT0 low and reset.')
    except (ImportError,ValueError,OSError,RuntimeError) as exc:
        parser.exit(1, f'\n{exc}. Check the adapter and loader, reset with BOOT0 high before retrying.\n')


if __name__ == '__main__':
    main()

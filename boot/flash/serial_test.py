"""Linux PTY integration of flash.py, including the pyserial baud switch."""
import os
import pty
import select
import struct
import subprocess
import sys
import tempfile
from pathlib import Path
import zlib


def read(fd, n):
    data = bytearray()
    while len(data) < n:
        if not select.select([fd], [], [], 5)[0]:
            raise TimeoutError('host did not send the expected packet')
        data.extend(os.read(fd, n-len(data)))
    return bytes(data)


with tempfile.TemporaryDirectory() as tmp:
    image=bytes(range(256))*81+b'xyz'
    path=Path(tmp)/'image.bin'
    path.write_bytes(image)
    for maximum in (5,10):
        master,slave=pty.openpty()
        try:
            cmd=[sys.executable, '-B', str(Path(__file__).parents[1]/'flash.py'), os.ttyname(slave), str(path), '--erase']
            with subprocess.Popen(cmd,stdout=subprocess.PIPE,stderr=subprocess.PIPE) as client:
                magic,length,checksum=struct.unpack('<4sII',read(master,12))
                assert magic==b'ECOS' and length<=8192
                os.write(master,b'G')
                assert zlib.crc32(read(master,length))==checksum
                os.write(master,b'\x06F'+bytes([maximum]))
                assert read(master,1)==bytes([maximum])
                os.write(master,b'S')
                assert read(master,1)==b'U'
                os.write(master,b'H')
                data=read(master,16)
                assert data[:12]==struct.pack('<4sII',b'FLS1',len(image),zlib.crc32(image))
                assert data[12:]==struct.pack('<I',zlib.crc32(data[:12]))
                for off in range(0,len(image),256):
                    os.write(master,b'G')
                    packet=read(master,264)
                    assert packet[:260]==struct.pack('<I',off)+image[off:off+256].ljust(256,b'\xff')
                    assert packet[260:]==struct.pack('<I',zlib.crc32(packet[:260]))
                    if off==256:
                        os.write(master,b'R')
                        assert read(master,264)==packet
                os.write(master,b'V'*6+b'\x06')
                out,err=client.communicate(timeout=5)
                assert client.returncode==0 and b'Verified CRC32' in out,(out,err)
        finally:
            os.close(master)
            os.close(slave)
        print(f'PASS pyserial PTY, {maximum} Mbaud negotiation, 82 pages with retransmit')

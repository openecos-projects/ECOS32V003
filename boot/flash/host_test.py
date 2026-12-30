"""Protocol tests for the actual Python client with a simulated serial endpoint."""
from pathlib import Path
import struct
import sys
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from flash import LOADER, program, manifest, page


class Peer:
    def __init__(self, image, rate, maximum=10, error=None):
        self.image, self.rate, self.error = image, rate, error
        self.baudrate, self.index = 115200, 0
        self.rx = bytearray()
        self.step = 0
        self.maximum = maximum
        self.retried = False

    def flush(self):
        pass

    def read(self, n):
        result = bytes(self.rx[:n])
        del self.rx[:n]
        return result

    def write(self, data):
        assert not self.rx, 'client sent before grant'
        if self.step == 0:
            self.magic, self.length, self.crc = struct.unpack('<4sII', data)
            assert self.magic == b'ECOS' and self.baudrate == 115200
            self.rx.extend(b'RG')
        elif self.step == 1:
            assert len(data) == self.length and zlib.crc32(data) == self.crc
            self.rx.extend(b'\x06F' + bytes([self.maximum]))
        elif self.step == 2:
            assert data == bytes([self.rate]) and self.baudrate == 115200
            self.rx.extend(b'S')
        elif self.step == 3:
            assert data == b'U' and self.baudrate == self.rate*1000000
            self.rx.extend(b'\xe2' if self.error=='id' else b'H')
        elif self.step == 4:
            magic, size, crc, tag = struct.unpack('<4sIII', data)
            assert magic==b'FLS1' and size==len(self.image) and crc==zlib.crc32(self.image)
            assert tag == zlib.crc32(data[:12])
            if self.error!='timeout':
                self.rx.extend(b'G')
        else:
            assert len(data)==264 and struct.unpack('<I',data[:4])[0]==self.index
            assert data[4:260]==self.image[self.index:self.index+256].ljust(256,b'\xff')
            assert zlib.crc32(data[:260])==struct.unpack('<I',data[260:])[0]
            if self.error=='repeat' or not self.retried:
                self.retried=True
                self.rx.extend(b'R')
            else:
                self.index += 256
                if self.index<len(self.image):
                    self.rx.extend(b'G')
                else:
                    self.rx.extend(b'V'*((len(self.image)+4095)//4096))
                    self.rx.extend(b'\xe5' if self.error=='verify' else b'\x06')
        self.step += 1
        return len(data)


loader=LOADER.read_bytes()
for length in (0,3,16777217):
    try:
        manifest(bytes(length))
    except ValueError:
        continue
    raise AssertionError('bad size accepted')
for size in (4,255,256,257,4096,4097,20739,1<<24):
    image=(bytes(range(256))*((size+255)//256))[:size]
    peer=Peer(image,10)
    assert program(peer,image,loader)==10 and peer.retried and not peer.rx
    assert peer.index==((size+255)//256)*256
for rate in (1,5):
    assert program(Peer(b'0123',rate,5),b'0123',loader,rate)==rate
for fault in ('id','timeout','repeat','verify','rate'):
    peer=Peer(b'0123',10,5 if fault=='rate' else 10,fault)
    try:
        program(peer,b'0123',loader,10)
    except (RuntimeError, ValueError):
        continue
    raise AssertionError(fault)
print('PASS host framing, 4 B..16 MiB, 1/5/10 Mbaud, retries and failure paths')

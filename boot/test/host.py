"""Exercise the real pyserial client against a local pseudo-terminal."""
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
    data = b''
    while len(data) < n:
        if not select.select([fd], [], [], 5)[0]:
            raise TimeoutError('serial uploader did not send the expected frame')
        data += os.read(fd, n-len(data))
    return data


with tempfile.TemporaryDirectory() as tmp:
    image = bytes(range(256)) * 80
    binary = Path(tmp) / 'image.bin'
    binary.write_bytes(image)
    for reply in (b'\x06', b'\x15'):
        master, slave = pty.openpty()
        try:
            cmd = [sys.executable, str(Path(__file__).parents[1]/'upload.py'), os.ttyname(slave), str(binary)]
            with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as client:
                assert read(master,12) == struct.pack('<4sII', b'ECOS',len(image),zlib.crc32(image))
                os.write(master,b'RG')
                assert read(master,len(image)) == image
                os.write(master,reply)
                out, err = client.communicate(timeout=5)
                assert client.returncode == (0 if reply==b'\x06' else 1), (out,err)
        finally:
            os.close(master)
            os.close(slave)
print('PASS uploader 20 KiB pseudo-terminal framing, ACK and NAK')

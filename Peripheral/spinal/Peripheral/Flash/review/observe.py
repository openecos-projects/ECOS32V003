"""Check that the documented *faults* reproduce on the reviewed revision."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[3] / 'target/flash-review'
for mhz in (50, 100):
    def log(mode, enabled=True):
        return (root / f'{str(enabled).lower()}-{mhz}' / f'{mode}.log').read_text()

    def require(condition, name):
        if not condition:
            raise SystemExit(f'{mhz} MHz: observation changed: {name}. Inspect traces before updating baseline.')
        print(f'{mhz} MHz REPRODUCED {name}')

    require('resp=00' in log(0, False) and 'PP=0' in log(0, False), 'read-only write reports OKAY')
    require('resp=00 CS=0' in log(0) and 'PP=1 polls=0 cs=0 n=40 quad=8' in log(0),
            'one-word program remains open through cycle 3900')
    require('op=32 bits=320001fc clocks=48 quad=16' in log(8) and 'PP=1' in log(8),
            'two pages merged into one program')
    for mode, mask in ((5,0), (15,1)):
        require('op=32 bits=32000120 clocks=40 quad=8 qdata=11223344' in log(mode),
                f'full word sent for WSTRB={mask}')
    require(len(re.findall('resp=00', log(11))) == 3 and
            re.findall(r'op=20 bits=20([0-9a-f]+)', log(11)) == ['345000','345000'],
            'three erase writes produce two commands at last address')
    require('polls=3 cs=1' in log(3) and 'bits=20123000' in log(3), 'isolated erase, BUSY 1/1/0')
    require('R=0' in log(14) and 'fsm=5' in log(14), 'stuck BUSY blocks subsequent XIP')
    require('bits=00010002' in log(4,False) and 'R=0' in log(4,False), 'QE held low repeats initialization')
    require(log(12,False).count('rd=44332211') == 2, 'wire bytes 44 33 22 11 map to AXI 0x44332211')
    require('quad=24 qdata=deadbeef' in log(13) and 'PP=1' in log(13), '20-cycle gap does not terminate program')

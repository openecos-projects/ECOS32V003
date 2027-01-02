"""Check transformed DEF pin locations and record preservation on a real 1.4 mm run."""
import argparse
import gzip
import os
from pathlib import Path
import re
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/'validation'))
from padpins import place_pins

cli = argparse.ArgumentParser(description=__doc__)
cli.add_argument('layout', type=Path)
args = cli.parse_args()
lef = Path(os.environ['ECC_PDK_ROOT'])/'IP/IO/lef/IC055L_GPIO3P3V_CDG_6M.lef'
with TemporaryDirectory() as tmp:
    shaped = Path(tmp)/'shaped.def.gz'
    place_pins(args.layout, shaped, lef)
    with gzip.open(shaped,'rt') as stream:
        text = stream.read()
    with gzip.open(args.layout,'rt') as stream:
        original = stream.read()
    pattern = r'\n  \+ LAYER MET4 \( 0 0 \) \( (\d+) (\d+) \)\n  \+ FIXED \( (\d+) (\d+) \) N ;'
    stripped, count = re.subn(pattern, '\n;', text)
    assert count == 56 and stripped == original
    for name, geometry in {
        'gpio_0': (21000,3815,171000,68600),
        'gpio_20': (3815,21000,1327585,537000),
        'gpio_30': (21000,3815,1086000,1327585),
        'clkin': (3815,21000,68600,186000),
    }.items():
        match = re.search(rf' - {name} .*?USE SIGNAL'+pattern, text)
        assert match and tuple(map(int,match.groups())) == geometry, name
    try:
        place_pins(shaped, Path(tmp)/'duplicate.def.gz', lef)
    except ValueError:
        pass
    else:
        raise AssertionError('Existing terminal geometry was overwritten')
print('PASS 56 MET4 terminals, four orientations, record preservation, duplicate rejection')

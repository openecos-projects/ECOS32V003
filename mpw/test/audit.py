#!/usr/bin/env python3
"""Negative controls on a disposable copy of real ECC DEF records."""
from pathlib import Path
import argparse
import gzip
from io import StringIO
import os
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/'backend'))
from audit import audit

cli = argparse.ArgumentParser(description=__doc__)
cli.add_argument('layout', type=Path)
cli.add_argument('bond', type=Path)
args = cli.parse_args()
lef = Path(os.environ['ECC_PDK_ROOT'])/'IP/IO/lef/IC055L_GPIO3P3V_CDG_6M.lef'
with gzip.open(args.layout, 'rt') as stream:
    original = stream.read()

def verify(text):
    return audit(StringIO(text),lef,args.bond)['defects']

assert not verify(original)
# Offset just one IO by 1 um. Both a physical break and a wiring plan mismatch
# must be visible even if the global PG connection declarations are intact.
pattern = r'(- outputs\.port\\\[0\\\]\.pad PDBSDU\s+\+ FIXED \( )(\d+)'
moved,n = re.subn(pattern,lambda m:m[1]+str(int(m[2])+1000),original)
assert n==1
errors = verify(moved)
assert all(errors.get(k) for k in ('bond','abutment','ring_overlap','gaps_um')), errors.keys()
# Relocate the ROM into SRAM0.
pattern = r'(- soc\.fabric\.xbar\.rom\.\w+ ics55_ecos_rom_1024x32_m8_b1\s+\+ FIXED \( )\d+ \d+'
overlap,n = re.subn(pattern,lambda m:m[1]+'174000 802800',original)
assert n==1 and verify(overlap)['macro_overlap']
# Change a complete named power net. The physical shapes still exist, so only
# checking for nonempty routes would miss the broken power assignment.
wrong,n = re.subn(r'(^\s*- )VDDIO(\s+\()',r'\1BROKEN_IO\2',original,flags=re.M)
assert n and verify(wrong)['missing_specialnets']
try:
    verify(original.rsplit('END DESIGN',1)[0])
except ValueError:
    pass
else:
    raise AssertionError('truncated DEF accepted')
print('PASS DEF controls: pin offset, broken abutment, macro overlap, missing supply, truncation')

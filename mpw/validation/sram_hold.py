"""Swap only the two SRAM1 address buffers selected by extracted timing."""
import argparse
from pathlib import Path
import re

cli=argparse.ArgumentParser(description=__doc__)
cli.add_argument('layout',type=Path)
cli.add_argument('netlist',type=Path)
cli.add_argument('destination',type=Path)
args=cli.parse_args()
layout=args.layout.read_text()
netlist=args.netlist.read_text()
for index in (1,11):
    wire=f'soc.fabric.sram1.word_regNext_{index}___buffer'
    row,=re.findall(rf'^ +- {re.escape(wire)} (.*?);',layout,re.M)
    if f'( soc.fabric.sram1.ram A[{index}] )' not in row or row.count('( ')!=2:
        raise ValueError(f'Unexpected loads on {wire}')
    driver,=re.findall(r'\( (\w+) Y \)',row)
    layout,n=re.subn(rf'^( +- {driver} )BUFX10_9TSVT ',r'\1BUFX10_9THVT ',layout,flags=re.M)
    netlist,m=re.subn(rf'^( *)BUFX10_9TSVT {driver} ',rf'\1BUFX10_9THVT {driver} ',netlist,flags=re.M)
    if n!=1 or m!=1:
        raise ValueError(f'Expected a single SVT driver for {wire}')
args.destination.mkdir()
(args.destination/'seeded.def').write_text(layout)
(args.destination/'seeded.v').write_text(netlist)

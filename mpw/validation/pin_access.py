"""Replace selected congested ICS55 masters by pin-compatible non-G variants in an ECO copy."""
import argparse
from collections import Counter
from decimal import Decimal
import json
import os
from pathlib import Path
import re

from eco_project import bind


MASTER = r'G(?:MX2X1|MXI2X2|XOR2X2|XNOR2X[12]|DFFRNQX1)_9T[LSH]VT'


def check_pair(name, lef, liberty):
    sizes, signatures = [], []
    for master in (name, name[1:]):
        block, = re.findall(rf'^MACRO {master}\s+(.*?)^END {master}$',lef,re.M|re.S)
        size, = re.findall(r'SIZE (\S+) BY (\S+) ;',block)
        sizes.append(tuple(map(Decimal,size)))
        cell, = re.findall(rf'^  cell \({master}\) \{{(.*?)^  \}}$',liberty,re.M|re.S)
        pins = sorted(re.findall(r'^  PIN (\S+)',block,re.M))
        arcs = re.findall(r'\b(function|next_state|clear|clocked_on|preset) : "(.*?)"',cell)
        if not pins or not arcs:
            raise ValueError(f'Missing pin or function information for {master}')
        signatures.append((pins,arcs))
    if signatures[0]!=signatures[1] or sizes[1][0]>sizes[0][0] or sizes[1][1]!=sizes[0][1]:
        raise ValueError(f'Incompatible replacement for {name}')


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('layout',type=Path)
    cli.add_argument('netlist',type=Path)
    cli.add_argument('output',type=Path)
    cli.add_argument('--project',type=Path,help='source ECO project for a new ECC routing project')
    cli.add_argument('--pwm', action='store_true',help='include the additional mux and XOR variants in the PWM trial')
    args=cli.parse_args()
    master = MASTER if not args.pwm else r'G(?:MX2X1|MXI2X[12]|XOR2X[12]|XNOR2X[12]|DFFRNQX1)_9T[LSH]VT'
    layout=args.layout.read_text()
    netlist=args.netlist.read_text()
    counts=Counter(re.findall(rf'^ +- \S+ ({master}) ',layout,re.M))
    if not counts or counts!=Counter(re.findall(rf'^ *({master}) ',netlist,re.M)):
        raise ValueError('Missing or mismatched master inventory')
    for vt in ('SVT','HVT','LVT'):
        root=Path(os.environ['ECC_PDK_ROOT'])/'IP/STD_cell'/f'ICsprout55_SC9T_BASIC_{vt}'
        lef=(root/f'lef/ICsprout55_9T{vt}_basic.lef').read_text()
        liberty=(root/f'liberty/ICsprout55_9T{vt}_ss_v1p08_125c_basic_nldm.lib').read_text()
        for name in counts:
            if name.endswith(vt):
                check_pair(name,lef,liberty)
    args.output.mkdir()
    for data,pattern,ext in [(layout,r'^( +- \S+ )','def'),(netlist,r'^( *)','v')]:
        data,n=re.subn(pattern+rf'({master}) ',lambda m:m[1]+m[2][1:]+' ',data,flags=re.M)
        if n!=sum(counts.values()):
            raise ValueError('Replacement count mismatch')
        (args.output/f'seeded.{ext}').write_text(data)
    (args.output/'replacements.json').write_text(json.dumps(counts,indent=2,sort_keys=True)+'\n')
    if args.project:
        dest=args.output.resolve()
        bind(args.project.resolve(),dest,dest/'seeded.def',dest/'seeded.v',
             [args.layout.resolve(),args.netlist.resolve()])


if __name__=='__main__':
    main()

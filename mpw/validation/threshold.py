"""Change drive threshold on selected cells with identical routing geometry."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re

from eco_project import bind, check_masters
from replay_eco import apply_changes


def check_variant(old, new, lefs):
    if old[:-3]!=new[:-3] or not re.fullmatch(r'(DEL4X1|CLKBUFX16|NOR3BX0P5|GAOI21X1|CLKINVX0P5|CLKNAND2X0P5|NAND4X0P5|DFFRNQX1)_9T[LSH]VT',old) or new[-3:] not in lefs:
        raise ValueError(f'Unexpected delay cell or drive change: {old}, {new}')
    def routing(master):
        vt=master[-3:]
        cell,=re.findall(rf'^MACRO {master}\s+(.*?)^END {master}$',lefs[vt],re.M|re.S)
        # The HVT/LVT implant markers differ. Compare placement, routing pins and obstructions.
        cell=re.sub(r'    LAYER [PN]VT\d+ ;\n(?:      RECT [^;]+ ;\n)+','',cell)
        return cell.replace('  OBS\n  END\n','').replace(master,'CELL')
    if routing(old)!=routing(new):
        raise ValueError(f'Routing geometry changed: {old}, {new}')


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    for key in ('project','layout','netlist','recipe','destination'):
        cli.add_argument(key,type=Path)
    args=cli.parse_args()
    spec=json.loads(args.recipe.read_text())
    if hashlib.sha256(args.layout.read_bytes()).hexdigest()!=spec['source_def_sha256']:
        raise ValueError('Different routing input')
    check_masters(args.layout,args.netlist)
    std=Path(os.environ['ECC_PDK_ROOT'])/'IP/STD_cell'
    lefs={vt:(std/f'ICsprout55_SC9T_BASIC_{vt}/lef/ICsprout55_9T{vt}_basic.lef').read_text()
          for vt in ('SVT','HVT','LVT')}
    for old,new in set(map(tuple,spec['masters'].values())):
        check_variant(old,new,lefs)
    text=apply_changes(args.layout.read_text(),spec['masters'])
    def swap(m):
        old, new=spec['masters'].get(m[3].lstrip('\\'),(m[2],m[2]))
        if m[2]!=old:
            raise ValueError(f'Unexpected Verilog master for {m[3]}')
        return m[1]+new+' '+m[3]+' '
    gates=re.sub(r'^( *)(\w+_9T\w+) (\S+) ',swap,args.netlist.read_text(),flags=re.M)
    dest=args.destination.resolve()
    dest.mkdir()
    (dest/'seeded.def').write_text(text)
    (dest/'seeded.v').write_text(gates)
    bind(args.project.resolve(),dest,dest/'seeded.def',dest/'seeded.v',
         [args.layout.resolve(),args.netlist.resolve(),args.recipe.resolve()])


if __name__=='__main__':
    main()

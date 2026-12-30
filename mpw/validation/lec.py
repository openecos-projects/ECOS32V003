"""Separate ECC/Kepler run from the original flat floorplan to the filler netlist."""
import argparse
import hashlib
import gzip
import re
import json
from pathlib import Path
import subprocess

cli = argparse.ArgumentParser(description=__doc__)
cli.add_argument('floorplan',type=Path)
cli.add_argument('routed',type=Path)
cli.add_argument('project',type=Path)
args=cli.parse_args()

def output(ws,stage):
    steps=json.loads((ws/'home/flow.json').read_text())['steps']
    step=next(row for row in steps if row['name']==stage)
    if step['state']!='Success':
        raise ValueError(f'Incomplete checkpoint {stage}')
    return (ws/step['directory']/'output'/f'ChipTop_{stage}.v.gz').resolve()

p=args.project.resolve()
p.mkdir(exist_ok=False,parents=True)
source=args.routed.resolve().parent
original=output(args.floorplan,'post_floorplan')
gate=output(args.routed,'filler')
# Sizer emits empty instances for the supply-only IO cells. Their Liberty
# definitions omit the physical PG pins. Normalize only these eight explicit
# supply pairs in a temporary copy, and leave every functional pin untouched.
golden=p/'ChipTop_floorplan_logic.v.gz'
counts={'VSSD':0,'VDDD':0}
with gzip.open(original,'rt') as src,gzip.open(golden,'wt') as dst:
    for line in src:
        m=re.fullmatch(r'(PV(SS|DD)2 IO_POWER_v(?:ss|dd)d_(?:bottom|left|right|top)_0 )\(\.V(SS|DD)D\(V(SS|DD)IO\)\);\s*',line)
        if m:
            if not (m[2]==m[3]==m[4]) or not m[1].startswith('PV'+m[2]+'2 IO_POWER_v'+m[2].lower()+'d_'):
                raise ValueError('Unexpected IO supply assignment')
            counts['V'+m[2]+'D']+=1
            line=m[1]+'();\n'
        dst.write(line)
if counts!={'VSSD':4,'VDDD':4}:
    raise ValueError('Check PG-only cell interface before running LEC')
for item in ('timing.toml','process','rtl'):
    (p/item).symlink_to(source/item)
lines=(source/'ecc.toml').read_text().splitlines()
lines=[s for s in lines if not s.startswith(('def=','netlist=','golden_netlist='))]
lines.insert(lines.index('[design]')+1,f'netlist="{gate}"\ngolden_netlist="{golden}"')
(p/'ecc.toml').write_text('\n'.join(lines)+'\n')
subprocess.run(['ecc','run','--project',p,'--workspace','proof','--from','post_route_lec','--to','post_route_lec','--plain'],check=True)
result=json.loads(next((p/'proof').glob('*/feature/post_route_lec.step.json')).read_text())
result['pg_only_normalization']=counts
result['original_sha256']=hashlib.sha256(original.read_bytes()).hexdigest()
for key,src in [('gate',gate),('golden',golden)]:
    if hashlib.sha256(src.read_bytes()).hexdigest()!=result['lec'][key+'_sha256']:
        raise ValueError('LEC input mismatch')
    result['lec'][key+'_verilog']=src.name
if not result['lec']['proven']:
    raise ValueError('Not proven')
(p/'floorplan_to_filler.json').write_text(json.dumps(result,indent=2)+'\n')

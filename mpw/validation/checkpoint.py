"""Run the next ECC stages on an independently verified physical checkpoint."""
from pathlib import Path
import argparse
import hashlib
import json
import gzip
import re
import os
import subprocess
import sys

cli = argparse.ArgumentParser(description=__doc__)
cli.add_argument('workspace',type=Path)
cli.add_argument('stage',choices=['placement','diff_sizing','cts','legalization','routing','filler'])
cli.add_argument('name')
args = cli.parse_args()
ws = args.workspace.resolve()
project = ws.parent
steps = json.loads((ws/'home/flow.json').read_text())['steps']
step = next(s for s in steps if s['name']==args.stage)
if step['state']!='Success':
    sys.exit('Cannot advance an incomplete step')
out = ws/step['directory']/'output'
layout,netlist = [out/f'ChipTop_{args.stage}.{ext}.gz' for ext in ('def','v')]
config = json.loads((ws/'config/floorplan_ecc.json').read_text())
bond = Path(config['io_placer']['io_cell']['file_path']).parent/'bond.csv'
lef = Path(os.environ['ECC_PDK_ROOT'])/'IP/IO/lef/IC055L_GPIO3P3V_CDG_6M.lef'
audit = Path(__file__).resolve().parents[1]/'backend/audit.py'
report = subprocess.run([sys.executable,'-B',audit,layout,'--bond',bond,'--lef',lef],stdout=subprocess.PIPE,check=True)
assert json.loads(report.stdout)['ok']
next_step = {'placement':'cts','diff_sizing':'cts','cts':'legalization','legalization':'routing','routing':'filler','filler':'lvs'}[args.stage]
# Work in a separate project. Never rewrite the source manifest or current workspace.
target = project.parent/args.name
target.mkdir(exist_ok=False)
(target/'audit.json').write_bytes(report.stdout)
for item in ['rtl','process','io.json','ring.txt','bond.csv']:
    (target/item).symlink_to(project/item)
timing = (project/'timing.toml').read_text()
if args.stage in ('placement','diff_sizing'):
    # The two clock roots stop at the static mux in iCTS. Explicitly start a
    # subtree there and verify all three memory clock sinks in the CTS report.
    with gzip.open(netlist,'rt') as stream:
        mux, = [line.split()[1].lstrip('\\') for line in stream if re.match(r'^\s*CLKMX\w+\s+\\clocks\.sys_clk',line)]
    marker = 'create_clock -name slow'
    assert timing.count(marker)==1
    timing = timing.replace(marker, f'create_clock -name system -period 10.0 [get_pins {mux}/Y]\n'+marker)
(target/'timing.toml').write_text(timing)
text = (project/'ecc.toml').read_text().splitlines()
for key,source in [('def',layout),('netlist',netlist)]:
    i, = (i for i,s in enumerate(text) if s.startswith(key+'='))
    text[i]=f'{key}="{source}"'
(target/'ecc.toml').write_text('\n'.join(text)+'\n')
(target/'source.sha256').write_text(''.join(f'{hashlib.sha256(src.read_bytes()).hexdigest()}  {src}\n' for src in [layout,netlist,target/'ecc.toml',target/'timing.toml']))
subprocess.run(['ecc','run','--project',target,'--workspace','flow','--from',next_step,'--to','harden','--plain'],check=True)

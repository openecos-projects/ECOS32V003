"""Screen GPIO sizing with OpenSTA, legalize the result and prepare a separate routing project."""
import argparse
import gzip
import json
import os
from pathlib import Path
import shutil
import subprocess

from eco_project import bind, check_masters
from hold_eco import run_stage
from replay_eco import apply_changes


def changes(path):
    result = {}
    for line in path.read_text().splitlines():
        inst, old, new = line.split()
        first, previous = result.get(inst, (old, old))
        if previous != old:
            raise ValueError(f'Inconsistent replacement history on {inst}')
        result[inst] = first, new
    return {k:v for k,v in result.items() if v[0]!=v[1]}


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('routed', type=Path, help='ECC project with completed RCX in flow')
    cli.add_argument('sizer_workspace', type=Path)
    cli.add_argument('layout', type=Path, help='uncompressed DEF used to start routing')
    cli.add_argument('netlist', type=Path, help='uncompressed netlist used to start routing')
    cli.add_argument('destination', type=Path)
    args = cli.parse_args()
    root = Path(__file__).resolve().parents[2]
    project = args.routed.resolve()
    ws = project/'flow'
    dest = args.destination.resolve()
    layout, netlist = args.layout.resolve(), args.netlist.resolve()
    check_masters(layout, netlist)
    for source in (layout, netlist):
        with gzip.open(ws/'origin'/f'ChipTop_eco{source.suffix}.gz','rb') as stream:
            if stream.read()!=source.read_bytes():
                raise ValueError('Sizing requires the original routing input pair')
    steps = {s['name']:s for s in json.loads((ws/'home/flow.json').read_text())['steps']}
    if steps['rcx']['state']!='Success':
        raise ValueError('Incomplete RCX')
    output = ws/steps['rcx']['directory']/'output'
    dest.mkdir()
    mapped = dest/'mapped.v'
    with gzip.open(output/'ChipTop_rcx.v.gz','rb') as inp, mapped.open('wb') as out:
        shutil.copyfileobj(inp,out)
    env = dict(os.environ, CORNER='ss', PLL_MODE='0', MPW_LOAD_PF='7', MPW_PROPAGATED='1',
               MPW_SPEF=str(output/'ChipTop_Cworst_125C.spef.gz'), NETLIST=str(mapped),
               MPW_GPIO_TRIAL=str(dest))
    with (dest/'sweep.log').open('w') as log:
        subprocess.run(['sta','-no_init','-exit','mpw/backend/modes.tcl'],cwd=root,env=env,
                       stdout=log,stderr=subprocess.STDOUT,check=True)
    if 'FINISHED' not in (dest/'sweep.log').read_text():
        raise ValueError('OpenSTA did not finish the sizing sweep')
    trial = dest/'trial.def'
    trial.write_text(apply_changes(layout.read_text(),changes(dest/'changes.txt')))
    scripts, = args.sizer_workspace.resolve().glob('*_timing_optimization_sizer/script')
    placed = dest/'legalized'
    run_stage(placed,scripts,trial,netlist,{},resize=True)
    bind(project,dest,placed/'eco.def',placed/'eco.v',[layout,netlist,dest/'changes.txt'])


if __name__=='__main__':
    main()

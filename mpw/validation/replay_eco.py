"""Apply checked, design-specific ECO lists to the matching pipelined ChipTop layout."""
import argparse
import hashlib
import json
from pathlib import Path
import re

from eco_project import check_masters
from hold_eco import run_stage


def apply_changes(layout, changes):
    pending = changes.copy()
    def resize(match):
        inst, old = match.groups()
        key = inst.replace('\\','') if inst not in pending else inst
        if key not in pending:
            return match[0]
        expected, new = pending.pop(key)
        if expected != old or not re.fullmatch(r'\w+_9T[SLH]VT',new):
            raise ValueError(f'Unexpected cell at {inst}')
        return f'    - {inst} {new} '
    data = re.sub(r'^    - (\S+) (\w+_9T\w+) ',resize,layout,flags=re.M)
    if pending:
        raise ValueError('Missing ECO instances')
    return data


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('workspace',type=Path,help='pipelined Sizer workspace')
    cli.add_argument('source',type=Path,help='routed trial input directory from pin_access.py')
    cli.add_argument('output',type=Path)
    cli.add_argument('--pwm',action='store_true',help='use the registered PWM trial and its sized layout')
    cli.add_argument('--variant',choices=['board','board_sl','extra'],default='extra',
                     help='PWM trial to reproduce')
    args=cli.parse_args()
    scripts,=args.workspace.resolve().glob('*_timing_optimization_sizer/script')
    manifests=Path(__file__).resolve().parents[1]/'reports/validation/timing-driven'
    if args.pwm:
        manifests=manifests/'pwm'
        stages={'board':('pwmfast','board'), 'board_sl':('pwmfast','board','board_sl'),
                'extra':('pwmfast','extra')}[args.variant]
        layout,netlist=[args.source.resolve()/'legalized'/f'eco.{ext}' for ext in ('def','v')]
    else:
        stages=('inputs','receive')
        layout,netlist=[args.source.resolve()/f'seeded.{ext}' for ext in ('def','v')]
    check_masters(layout,netlist)
    dest=args.output.resolve()
    dest.mkdir()
    for stage in stages:
        spec=json.loads((manifests/f'{stage}.json').read_text())
        if hashlib.sha256(layout.read_bytes()).hexdigest()!=spec['source_def_sha256']:
            raise ValueError('Different placement or netlist. Re-analyze the current extracted paths before resizing.')
        prefix=spec['prefix']
        if prefix not in ('actual','fix','pwm','final','slow','margin'):
            raise ValueError('Unexpected ECO name')
        trial=dest/prefix
        data=apply_changes(layout.read_text(),spec['masters'])
        source=dest/f'{stage}.def'
        source.write_text(data)
        metrics=run_stage(trial,scripts,source,netlist,spec['targets'],delay_cell=spec['delay_cell'])
        layout,netlist=trial/'eco.def',trial/'eco.v'
        check_masters(layout,netlist)
        inserted=len(re.findall(rf'^    - {prefix}_hold\d+ {spec["delay_cell"]} ',layout.read_text(),re.M))
        if inserted!=metrics['requested_delays']:
            raise ValueError('Delay count mismatch')
        (trial/'metrics.json').write_text(json.dumps(metrics,indent=2)+'\n')


if __name__=='__main__':
    main()

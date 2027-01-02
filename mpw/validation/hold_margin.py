"""Trial a single localized delay on short register paths identified by extracted STA."""
import argparse
from pathlib import Path
import json
import re

from eco_project import bind
from hold_eco import run_stage, violations


def ecc_pins(workspace):
    steps=json.loads((workspace/'home/flow.json').read_text())['steps']
    step,=[s for s in steps if s['name']=='sta' and s['state']=='Success']
    root=workspace/step['directory']
    pins=set()
    for corner in json.loads((root/'feature/sta_published_corners.json').read_text())['corners']:
        report=root/'report'/corner/'timing_min_reg2reg.rpt'
        for path in report.read_text().split('  Startpoint: ')[1:]:
            if 'VIOLATED' not in path:
                continue
            row=path.partition('data arrival time')[0].strip().splitlines()[-1]
            pin=row.split()[0]
            if not re.fullmatch(r'[\w.\[\]/]+/D',pin):
                raise ValueError(f'Check pin type for {pin}')
            pins.add(pin)
    return pins


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('workspace',type=Path,help='Sizer workspace')
    cli.add_argument('project',type=Path,help='routing project that supplied the input pair')
    cli.add_argument('destination',type=Path)
    cli.add_argument('--ecc',type=Path,help='reference ECC STA workspace on the same design')
    cli.add_argument('--estimated',type=Path,help='Sizer min endpoint report')
    cli.add_argument('--opensta',type=Path,help='extracted mode report folder')
    cli.add_argument('--reserve',type=Path,help='checked second-pass pin list for this DEF')
    cli.add_argument('--delay',type=int,choices=(2,4),default=2)
    args=cli.parse_args()
    project=args.project.resolve()
    dest=args.destination.resolve()
    layout,netlist=[project/f'ChipTop_eco.{ext}.gz' for ext in ('def','v')]
    scripts,=args.workspace.resolve().glob('*_timing_optimization_sizer/script')
    pins=ecc_pins(args.ecc) if args.ecc else set()
    if args.estimated:
        pins.update(violations(args.estimated))
    if args.opensta:
        files=list(args.opensta.glob('*-min.rpt'))
        if len(files)!=26:
            cli.error('Expected 26 min endpoint reports')
        for path in files:
            pins.update(violations(path))
    if args.reserve:
        import gzip
        import hashlib
        spec=json.loads(args.reserve.read_text())
        with gzip.open(layout,'rb') as stream:
            if hashlib.file_digest(stream,'sha256').hexdigest()!=spec['source_def_sha256']:
                cli.error('Different input DEF for reserve ECO')
        if pins or args.delay!=2:
            cli.error('Reserve pass uses its own targets and DEL2X1')
        pins=set(spec['pins'])
    if not pins or any(not re.fullmatch(r'[\w.\[\]/]+/(D|RN|SN|A\[\d+\]|WEB\[\d+\])',pin) for pin in pins):
        cli.error('Expected a nonempty set of register or memory load pins')
    dest.mkdir()
    trial=dest/('reserve' if args.reserve else 'guard')
    metrics=run_stage(trial,scripts,layout,netlist,dict.fromkeys(sorted(pins),1),
                      delay_cell=f'DEL{args.delay}X1_9TSVT')
    (dest/'estimate.json').write_text(json.dumps(metrics,indent=2)+'\n')
    bind(project,dest,trial/'eco.def',trial/'eco.v',[layout,netlist,trial/'targets.txt'])


if __name__=='__main__':
    main()

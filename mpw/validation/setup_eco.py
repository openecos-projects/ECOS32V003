"""Evaluate an explicit 111 pad-drive trial and two targeted sizing passes on a pipelined MMIO project."""
import argparse
import json
import os
from pathlib import Path
import re

from hold_eco import run_stage


def critical_cells(report, available):
    replacements = {}
    for path in report.read_text().split('Startpoint: ')[1:]:
        if 'Endpoint: gpio_' not in path and 'Endpoint: soc.dma.' not in path:
            continue
        for line in path.splitlines():
            fields = line.split()
            if len(fields)!=8 or not fields[0].isdigit() or fields[5] not in ('^','v'):
                continue
            inst = fields[6].rsplit('/',1)[0]
            master = fields[7][1:-1]
            if not master.endswith('VT') or inst.startswith(('cts_','root_gate','clocks.','soc.rcc.')) or 'DFF' in master:
                continue
            base = master.split('_')[0]
            if base.startswith('G') and base[1:]+'_9TLVT' in available:
                base = base[1:]
            new = base+'_9TLVT'
            if base.startswith(('BUF','CLKBUF')) and float(fields[2])>0.07:
                new = 'BUFX12_9TLVT' if float(fields[1])>0.03 else 'BUFX8_9TLVT'
            elif base.startswith('MX2X') and inst.startswith('brake'):
                new = 'CLKMX2X4_9TLVT'
            if new != master and new in available:
                replacements[inst] = (master,new)
    return replacements


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('workspace',type=Path)
    cli.add_argument('hold_project',type=Path)
    cli.add_argument('output',type=Path)
    cli.add_argument('--drive-111',action='store_true',required=True,help='change S2 on 46 output pads for this experiment')
    args=cli.parse_args()
    scripts,=args.workspace.resolve().glob('*_timing_optimization_sizer/script')
    dest=args.output.resolve()
    dest.mkdir()
    prev=args.hold_project.resolve()/'trim'
    lef=Path(os.environ['ECC_PDK_ROOT'])/'IP/STD_cell/ICsprout55_SC9T_BASIC_LVT/lef/ICsprout55_9TLVT_basic.lef'
    available=set(re.findall(r'^MACRO (\S+)',lef.read_text(),re.M))
    results={}
    for stage in ('drive','first','second'):
        layout=(prev/'eco.def').read_text()
        changes={} if stage=='drive' else critical_cells(prev/'paths-max.rpt',available)
        straps=set()
        def resize(match):
            inst,old=match.groups()
            new=old
            if stage=='drive':
                pad=re.fullmatch(r'outputs\.port\\\[(\d+)\\\]\.pad_S2_TIELOX1_9TSVT_Y',inst)
                if pad and old=='TIELOX1_9TSVT':
                    straps.add(int(pad[1]))
                    new='TIEHIX1_9TSVT'
                elif inst.startswith('outputs.oe_'):
                    if old.startswith('OR3X0P5_'):
                        new='OR3X4_9TLVT'
                    elif re.match(r'G?BUFX[123]_',old):
                        new='BUFX8_9TLVT'
                    elif old.endswith('_9TSVT') and old.split('_')[0]+'_9TLVT' in available:
                        new=old.split('_')[0]+'_9TLVT'
            elif inst in changes:
                expected,new=changes.pop(inst)
                if old!=expected:
                    raise ValueError(f'Unexpected master for {inst}')
            return f'    - {inst} {new} '
        layout=re.sub(r'^    - (\S+) (\w+_9T\w+) ',resize,layout,flags=re.M)
        if changes or (stage=='drive' and straps!=set(range(46))):
            raise ValueError('Mismatch between timing paths, S2 ties and DEF')
        input_def=dest/f'{stage}.def'
        input_def.write_text(layout)
        path=dest/stage
        results[stage]=run_stage(path,scripts,input_def,prev/'eco.v',{},resize=True)
        prev=path
    (dest/'metrics.json').write_text(json.dumps(results,indent=2)+'\n')
    if min(results['second'][f'worst slack_{kind}'] for kind in ('min','max')) < 0:
        raise SystemExit('Estimated timing still violates the target')


if __name__=='__main__':
    main()

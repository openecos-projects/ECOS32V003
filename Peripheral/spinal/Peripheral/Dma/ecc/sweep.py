#!/usr/bin/env python3
"""Run independent ECC syn_sta workspaces and verify their actual synthesis and timing artifacts."""
import argparse
import concurrent.futures
import csv
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys

HERE = Path(__file__).resolve().parent
STRATEGIES = [f'{family} {i}' for family, count in [('BALANCE', 8), ('DELAY', 14), ('AREA', 13)] for i in range(count)]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def collect(project, workspace, strategy):
    root = project / workspace
    step = root / '01_synthesis_yosys'
    if json.loads((step / 'state.json').read_text())['state'] != 'Success':
        raise ValueError('step not successful')
    for name, source in [('DmaController.v', project/'rtl/DmaController.v'),
                         ('timing_constraints_template.tcl', project/'timing_constraints_template.tcl')]:
        if digest(root / 'origin' / name) != digest(source):
            raise ValueError(f'input mismatch: {name}')
    script = (step/'script/global_var.tcl').read_text()
    if 'set synth_strategy {'+strategy+'}' not in script or 'set clk_freq_mhz 80\n' not in script:
        raise ValueError('strategy/clock mismatch')
    if 'Found and reported 0 problems.' not in (step/'report/synthesis_check.rpt').read_text():
        raise ValueError('structural check failed')
    stats = json.loads((step/'feature/synthesis_stat.json').read_text())['modules']['\\DmaController']
    features = step/'feature/post_synthesis'
    timing = json.loads((features/'qor_summary.json').read_text())
    power = json.loads((features/'power_summary.json').read_text())
    paths = json.loads((features/'timing_paths.json').read_text())['paths']
    worst = min((p for p in paths if p['analysis_type']=='setup'),key=lambda p:p['slack_ns'])
    row = {'strategy':strategy, 'area_um2':stats['area'], 'cells':stats['num_cells']}
    for mode in ['setup', 'hold']:
        for key in ['wns','tns','nvp']:
            row[mode+'_'+key] = timing['summary'][mode][key]
    for k in ['cap','fanout','tran','tdrc']:
        row[k] = timing['design_statistics'][k]
    if row['tdrc'] != row['cap']+row['fanout']+row['tran']:
        raise ValueError('inconsistent TDRC')
    row.update(dynamic_uw=power['dynamic_uw'],leakage_uw=power['leakage_uw'],
               total_uw=round(power['dynamic_uw']+power['leakage_uw'],4),
               start=worst['start_point'],end=worst['end_point'])
    return row


def run(strategy, args):
    project=args.project
    workspace='default' if strategy=='DELAY 4' else strategy.lower().replace(' ','')
    if not args.collect and not (project/workspace).exists():
        print('START',strategy,flush=True)
        with (project/(workspace+'.log')).open('w') as f:
            subprocess.run(['ecc','run','--project',str(project),'--workspace',workspace,'--preset','syn_sta',
                            '--set','synthesis.strategy='+strategy],stdout=f,stderr=subprocess.STDOUT,check=True)
    return collect(project,workspace,strategy)


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('project',type=Path)
    parser.add_argument('--rtl',type=Path,help='initialize a new project with generated DmaController.v')
    parser.add_argument('--jobs',type=int,default=2)
    parser.add_argument('--collect',action='store_true')
    args=parser.parse_args()
    args.project=args.project.resolve()
    if args.rtl:
        args.project.mkdir(parents=True,exist_ok=False)
        (args.project/'rtl').mkdir()
        shutil.copyfile(args.rtl,args.project/'rtl/DmaController.v')
        for name in ['ecc.toml','timing_constraints_template.tcl']:
            shutil.copyfile(HERE/name,args.project/name)
    if not args.collect and not (args.project/'project.json').exists():
        subprocess.run(['ecc','check','--project',str(args.project)],check=True)
    rows=[]
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        futures={pool.submit(run,s,args):s for s in STRATEGIES}
        for f in concurrent.futures.as_completed(futures):
            try:
                row=f.result()
            except Exception as err:
                print('FAILED',futures[f],err,flush=True)
                continue
            rows.append(row)
            print('OK',row['strategy'],row['setup_wns'],row['tdrc'],row['area_um2'],flush=True)
            target=args.project/'sweep.csv'
            with target.with_suffix('.tmp').open('w',newline='') as fp:
                writer=csv.DictWriter(fp,fieldnames=list(row),lineterminator='\n')
                writer.writeheader()
                writer.writerows(sorted(rows,key=lambda x:STRATEGIES.index(x['strategy'])))
            target.with_suffix('.tmp').replace(target)
    return int(len(rows)!=len(STRATEGIES))


if __name__=='__main__':
    sys.exit(main())

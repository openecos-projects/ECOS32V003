"""Check OpenSTA on stock vs fixed-drive timing views with the same extracted nets."""
import argparse
import concurrent.futures
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from pad_arc_check import require_drive_111, specialize


def metrics(text):
    if 'FLASH IN' not in text or 'CLOCKS propagated' not in text or re.search(r'^Error',text,re.M):
        raise ValueError('Incomplete OpenSTA report')
    values=re.findall(r'^(worst slack|tns) (min|max) ([-.\d]+)',text,re.M)
    if len(values)!=4:
        raise ValueError('Expected min/max WNS and TNS')
    return {(k,delay):float(v) for k,delay,v in values}


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('workspace',type=Path)
    cli.add_argument('diagnostic',type=Path)
    cli.add_argument('--jobs',type=int,default=4)
    cli.add_argument('--summarize',action='store_true',help='check the completed ECC diagnostic and compare existing OpenSTA logs')
    args=cli.parse_args()
    root=Path(__file__).resolve().parents[2]
    ws=args.workspace.resolve()
    diagnostic=args.diagnostic.resolve()
    info=json.loads((diagnostic/'diagnostic.json').read_text())
    filler,=ws.glob('*_filler_ecc/output/ChipTop_filler.v.gz')
    if hashlib.sha256(filler.read_bytes()).hexdigest()!=info['netlist_sha256']:
        sys.exit('Different reference netlist')
    pdk=Path(os.environ['ECC_PDK_ROOT'])
    for item in info['libraries']:
        stock=pdk/'IP/IO/liberty'/item['name']
        if specialize(stock.read_text())!=(diagnostic/item['name']).read_text():
            sys.exit('Diagnostic timed arcs do not match the stock tables')
    out=diagnostic/'opensta-comparison'
    tcl=out/'compare.tcl'
    if not args.summarize:
        out.mkdir(exist_ok=True)
        source=(root/'mpw/backend/modes.tcl').read_text()
        if source.count('$root/IP/IO/liberty/')!=1:
            sys.exit('Cannot identify IO Liberty input')
        tcl.write_text(source.replace('$root/IP/IO/liberty/','$::env(TRIAL_LIB_DIR)/'))
    rcx,=ws.glob('*_rcx_ecc/output')
    with gzip.open(rcx/'ChipTop_rcx.v.gz','rt') as f:
        mapped=f.read()
    if require_drive_111(mapped)!=138:
        sys.exit('Expected 138 high drive-select ties')
    jobs=[]
    for load in ('7','11.4451'):
        base=ws/'sta-modes'/f'extracted-{load}'
        if (base/'mapped.v').read_text()!=mapped:
            sys.exit('OpenSTA input changed')
        jobs.extend((load,f) for f in sorted(base.glob('*.log')))
    if len(jobs)!=52:
        sys.exit('Expected 52 stock timing runs')
    def compare(job):
        load,stock=job
        mode,corner,rc=stock.stem.split('-',2)
        env=dict(os.environ,PLL_MODE=mode,CORNER=corner,MPW_PROPAGATED='1',MPW_LOAD_PF=load,
                 NETLIST=str(stock.parent/'mapped.v'),MPW_SPEF=str(rcx/f'ChipTop_{rc}.spef.gz'),
                 TRIAL_LIB_DIR=str(diagnostic))
        for name in ('MPW_GPIO_TRIAL','MPW_PATH_PREFIX','MPW_ELECTRICAL'):
            env.pop(name,None)
        log=out/f'{load}-{stock.name}'
        if not args.summarize:
            with log.open('w') as stream:
                subprocess.run(['sta','-no_init','-exit',tcl],cwd=root,env=env,stdout=stream,
                               stderr=subprocess.STDOUT,check=True)
        ref,test=metrics(stock.read_text()),metrics(log.read_text())
        return max(abs(ref[k]-test[k]) for k in ref)
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        diffs=list(pool.map(compare,jobs))
    result=dict(runs=len(diffs),same_reported_metrics=diffs.count(0),max_abs_difference_ns=max(diffs),
                reported_digits=4,metrics=['setup WNS','hold WNS','setup TNS','hold TNS'])
    if args.summarize:
        trial=diagnostic/'flow'
        for current in (ws,trial):
            steps={s['name']:s for s in json.loads((current/'home/flow.json').read_text())['steps']}
            if steps['sta']['state']!='Success':
                raise ValueError(f'Incomplete ECC run in {current}')
        for ext in ('v','def'):
            name=f'ChipTop_filler.{ext}.gz'
            original,=ws.glob(f'*_filler_ecc/output/{name}')
            if original.read_bytes()!=(trial/'origin'/name).read_bytes():
                raise ValueError('Filler checkpoint mismatch')
        diagnostic_sta,=trial.glob('*_sta_ecc/feature')
        stock_sta,=ws.glob('*_sta_ecc/feature')
        corners=json.loads((diagnostic_sta/'sta_published_corners.json').read_text())['corners']
        if len(corners)!=13 or corners!=json.loads((stock_sta/'sta_published_corners.json').read_text())['corners']:
            raise ValueError('Corner set mismatch')
        reports={}
        for corner in corners:
            sdc='post_CTS/'+corner.replace('/','_')+'.tcl'
            if (ws/'origin'/sdc).read_bytes()!=(trial/'origin'/sdc).read_bytes():
                raise ValueError(f'SDC differs at {corner}')
            row={}
            for label,path in [('stock',stock_sta),('fixed_drive_111',diagnostic_sta)]:
                data=json.loads((path/corner/'qor_summary.json').read_text())
                row[label]=dict(summary=data['summary'],electrical_violations=data['design_statistics']['tdrc'])
            reports[corner]=row
        diagnostic_info=json.loads((diagnostic_sta/'sta.step.json').read_text())['sta']
        result.update(analysis=info['analysis'],filler_netlist_sha256=info['netlist_sha256'],
                      high_ties=info['high_ties'],ecc=reports,
                      diagnostic_counts={k:v for k,v in diagnostic_info.items() if k.endswith('_count')},
                      diagnostic_modeling_warnings=diagnostic_info['modeling_warnings'])
    print(json.dumps(result,indent=2))
    if any(diffs):
        sys.exit('Review differences between the stock and fixed-drive views')


if __name__=='__main__':
    main()

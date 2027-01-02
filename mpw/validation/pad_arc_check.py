"""Isolate the PDBSDU conditional-arc issue in a separate diagnostic ECC run.

This produces a local derivative of the timing library for a fixed 111 drive.
Keep the stock-library reports and audit them independently.
"""
import argparse
from collections import Counter
import gzip
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tomllib


def require_drive_111(netlist):
    pads=re.findall(r'^PDBSDU (.*)$',netlist,re.M)
    if len(pads)!=46 or netlist.count('PDBSDU')!=46:
        raise ValueError('Expected 46 PDBSDU instances')
    highs=Counter(re.findall(r'^TIEHIX1_9TSVT \S+ +\(\.Y\((\\\S+) \)\);',netlist,re.M))
    selected=set()
    for line in pads:
        for pin in ('S0','S1','S2'):
            net,=re.findall(rf'\.{pin}\((\\\S+) \)',line)
            if highs[net]!=1 or net in selected:
                raise ValueError(f'{net} is not a unique high tie')
            selected.add(net)
    uses=Counter(re.findall(r'\(\\(outputs\.port\[\d+\]\.pad_S[012]) \)',netlist))
    if any(uses[n[1:]]!=2 for n in selected):
        raise ValueError('Unexpected additional S0/S1/S2 connections')
    return len(selected)


def specialize(text):
    before,cell,after=text.partition('  cell (PDBSDU) {')
    if not cell:
        raise ValueError('PDBSDU absent')
    body,next_cell,tail=after.partition('\n  cell (')
    inventory=Counter()
    def select(match):
        arc=match[0]
        pin,=re.findall(r'related_pin : "(.*?)";',arc)
        if pin not in ('A','OE'):
            return arc
        kind,=re.findall(r'timing_type : (\w+);',arc)
        when=re.findall(r'^        when : "(.*?)";',arc,re.M)
        inventory[pin,kind,when[0] if when else 'fallback']+=1
        if when!=['(S0&S1&S2)']:
            return ''
        # The condition has been proven constant in the supplied netlist.
        # Use the vendor table exactly as written, including rise/fall and slew.
        return re.sub(r'^        (?:when|sdf_cond) : .*?;\n','',arc,flags=re.M)
    body=re.sub(r'^      timing \(\) \{.*?^      \}\n',select,body,flags=re.M|re.S)
    conditions=['fallback']+['('+ '&'.join(('' if mask & (1<<i) else '!')+f'S{i}' for i in range(3))+')' for mask in range(8)]
    expected=Counter((pin,kind,cond) for pin,kind in [('A','combinational'),('OE','three_state_enable'),('OE','three_state_disable')] for cond in conditions)
    if inventory!=expected:
        raise ValueError('Unexpected PDBSDU output timing arc inventory')
    return before+cell+body+next_cell+tail


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('project',type=Path)
    cli.add_argument('destination',type=Path)
    cli.add_argument('--parallel-corners',type=int,default=1)
    args=cli.parse_args()
    src=args.project.resolve()
    dest=args.destination.resolve()
    ws=src/'flow'
    steps={s['name']:s for s in json.loads((ws/'home/flow.json').read_text())['steps']}
    if any(steps[key]['state']!='Success' for key in ('filler','drc','lvs','post_route_lec')):
        raise ValueError('Physical checkpoints or LEC incomplete')
    fp=ws/steps['filler']['directory']/'output'
    layout=fp/'ChipTop_filler.def.gz'
    gates=fp/'ChipTop_filler.v.gz'
    with gzip.open(gates,'rt') as stream:
        count=require_drive_111(stream.read())
    report=dict(analysis='diagnostic_fixed_drive_111',high_ties=count,output_arcs_per_pad=3,
                netlist_sha256=hashlib.sha256(gates.read_bytes()).hexdigest(),libraries=[])
    text=(src/'ecc.toml').read_text()
    config=tomllib.loads(text)
    dest.mkdir()
    for item in ('process','rtl','bond.csv','ring.txt','io.json','timing.toml'):
        (dest/item).symlink_to(src/item)
    for row in config['params']['sta']['liberty']:
        io,=[Path(p) for p in row['path'] if '/IO/liberty/' in p]
        trial=dest/io.name
        trial.write_text(specialize(io.read_text()))
        report['libraries'].append(dict(name=io.name,source_sha256=hashlib.sha256(io.read_bytes()).hexdigest(),
                                         diagnostic_sha256=hashlib.sha256(trial.read_bytes()).hexdigest()))
        text=text.replace(str(io),str(trial))
    for key,path in [('netlist',gates),('def',layout)]:
        text,n=re.subn(rf'^{key}=.*$',f'{key}="{path}"',text,flags=re.M)
        if n!=1:
            raise ValueError('Expected one '+key)
    (dest/'ecc.toml').write_text(text)
    (dest/'diagnostic.json').write_text(json.dumps(report,indent=2)+'\n')
    subprocess.run(['ecc','run','--project',dest,'--workspace','flow','--from','rcx','--to','sta',
                    '--set','rcx.thread_num=8','--set',f'sta.max_parallel_corners={args.parallel_corners}','--plain'],check=True)


if __name__=='__main__':
    main()

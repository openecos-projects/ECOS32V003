"""Replay a localized output-path ECO on an exact PWM routing input."""
import argparse
import hashlib
import json
from pathlib import Path
import re

from eco_project import bind, check_masters
from hold_eco import run_stage
from replay_eco import apply_changes


def remove_buffers(text, names):
    if not names:
        return text
    header, rest = text.split('\nNETS ')
    body, footer = rest.split('END NETS')
    nets = {}
    connections = {}
    for row in body.split(';'):
        if not row.strip().startswith('-'):
            continue
        name = row.split()[1]
        nets[name] = row
        for inst, pin in re.findall(r'\( (\S+) (\S+) \)',row):
            if pin in ('A','Y'):
                connections[inst,pin] = name
    if len(nets) != int(body.split()[0]):
        raise ValueError('Unexpected net inventory')
    for inst in names:
        src = connections[inst,'A']
        dst = connections[inst,'Y']
        if any('+ USE SIGNAL' not in nets[k] or '( PIN ' in nets[k] for k in (src,dst)):
            raise ValueError(f'Not an internal data net at {inst}')
        sinks = re.findall(r'\( \S+ \S+ \)',nets.pop(dst))
        sinks.remove(f'( {inst} Y )')
        pin = f'( {inst} A )'
        if not sinks or nets[src].count(pin)!=1:
            raise ValueError(f'Invalid buffer fanout at {inst}')
        nets[src] = nets[src].replace(pin,' '.join(sinks))
    wanted = set(names)
    def delete(m):
        if m[1] in wanted:
            wanted.remove(m[1])
            return ''
        return m[0]
    header = re.sub(r'^    - (\S+) (?:G|CLK)?BUFX\w+_9T[LSH]VT [^\n]+;\n',delete,header,flags=re.M)
    if wanted:
        raise ValueError('Cannot remove anything except a non-inverting buffer')
    header = re.sub(r'^COMPONENTS (\d+) ;',lambda m:f'COMPONENTS {int(m[1])-len(names)} ;',header,flags=re.M)
    return header+f'\nNETS {len(nets)} ;'+';'.join(nets.values())+';\nEND NETS'+footer


def prepare(layout, spec):
    data = layout.read_bytes()
    if hashlib.sha256(data).hexdigest()!=spec['source_def_sha256']:
        raise ValueError('Different routing input. Re-evaluate paths before applying changes.')
    text = apply_changes(data.decode(),spec['masters'])
    text = remove_buffers(text,spec['removed'])
    if spec['reference']:
        pin = '( clocks.sys_clk_BUFX5_9TLVT_Y_A_CLKMX2X0P5_9TSVT_Y A )'
        root = '    - clocks.clkin ( p_clk XC )'
        if text.count(pin)!=1 or text.count(root)!=1:
            raise ValueError('Unexpected CLKIN topology')
        text = text.replace(pin,'').replace(root,root+' '+pin)
    if hashlib.sha256(text.encode()).hexdigest()!=spec['trial_def_sha256']:
        raise ValueError('Unexpected trial layout')
    return text


if __name__=='__main__':
    cli=argparse.ArgumentParser(description=__doc__)
    for arg in ('workspace','project','layout','netlist','recipe','destination'):
        cli.add_argument(arg,type=Path)
    args=cli.parse_args()
    check_masters(args.layout,args.netlist)
    trial=prepare(args.layout,json.loads(args.recipe.read_text()))
    dest=args.destination.resolve()
    dest.mkdir()
    source=dest/'trial.def'
    source.write_text(trial)
    scripts,=args.workspace.resolve().glob('*_timing_optimization_sizer/script')
    legal=dest/'legalized'
    run_stage(legal,scripts,source,args.netlist.resolve(),{},resize=True)
    bind(args.project.resolve(),dest,legal/'eco.def',legal/'eco.v',
         [args.layout.resolve(),args.netlist.resolve(),args.recipe.resolve()])

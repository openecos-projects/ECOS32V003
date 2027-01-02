"""Run a load-specific hold ECO from an ECC Sizer setup export, without changing its workspace."""
import argparse
import json
import math
from pathlib import Path
import re
import subprocess
import sys

from eco_project import bind


def violations(path):
    result = {}
    for line in path.read_text().splitlines():
        if 'VIOLATED' not in line:
            continue
        fields = line.split()
        pin = fields[0]
        if not re.fullmatch(r'[\w.\[\]/]+/[\w\[\]]+', pin):
            raise ValueError(f'Expected a register or memory pin, got {pin}')
        result[pin] = max(result.get(pin, 0), -float(fields[-2]))
    return result


def plan(stage, slow, fast):
    if stage == 'seed':
        # Large skew on the Gray monitor and dedicated asynchronous inputs.
        return {pin: 5 if pin.startswith('clocks.sample_meta_') else 6
                for pin, deficit in slow.items() if pin.endswith('/D') and
                (pin.startswith('clocks.sample_meta_') or ('buffers_0_reg_p' in pin and deficit > 0.4))}
    # DEL4X1 estimates in ns, rounded up. Always re-evaluate both scenes after placement.
    return {pin: max(1, math.ceil((fast.get(pin, 0)+0.025)/0.115),
                     math.ceil((slow.get(pin, 0)+0.04)/0.33)) for pin in sorted(slow.keys() | fast.keys())}


def run_stage(directory, scripts, layout, netlist, targets, resize=False, delay_cell='DEL4X1_9TSVT', brake=None):
    directory.mkdir()
    if resize:
        (directory/'resize.flag').touch()
    rc = directory/'eco.rc'
    env = (scripts/'hold.env_file').read_text()
    source = scripts/'hold.rc_file'
    if env.count(str(source)) != 1:
        raise ValueError('Missing hold RC file')
    (directory/'eco.env').write_text(env.replace(str(source), str(rc)))
    cmd = (scripts/'hold.cmd_file').read_text().splitlines()
    for key, path in [('-def',layout),('-v',netlist)]:
        i, = [i for i, line in enumerate(cmd) if line.startswith(key+' ')]
        cmd[i] = f'{key} {path}'
    (directory/'eco.cmd').write_text('\n'.join(line for line in cmd if not line.startswith(('-def_out','-verilog_out')))+'\n')
    (directory/'targets.txt').write_text(''.join(f'{pin} {count}\n' for pin,count in targets.items()))
    if delay_cell not in ('DEL2X1_9TSVT','DEL4X1_9TSVT'):
        raise ValueError('Unexpected delay cell')
    tcl = Path(__file__).with_suffix('.tcl').read_text().replace('DEL4X1_9TSVT',delay_cell)
    if brake is not None:
        if brake not in ('buffer16','buffer24'):
            raise ValueError('Unknown BKIN buffer placement')
        (directory/'brake.txt').write_text(brake+'\n')
    rc.write_text(source.read_text()+'\n'+tcl)
    with (directory/'sizer.log').open('w') as log:
        subprocess.run(['Sizer','-env','eco.env','-f','eco.cmd'],cwd=directory,
                       stdout=log,stderr=subprocess.STDOUT,check=True)
    text = (directory/'sizer.log').read_text()
    if 'ECO_COMPLETE' not in text or '[ERROR' in text:
        raise ValueError(f'Incomplete Sizer run in {directory}')
    metrics = {f'{name}_{delay}':float(value) for name,delay,value in
               re.findall(r'^(worst slack|tns) (min|max) ([-.\d]+)',text,re.M)}
    if len(metrics)!=4:
        raise ValueError('Missing timing metrics')
    metrics.update(requested_delays=sum(targets.values()), endpoints=len(targets))
    print(directory.name,metrics,flush=True)
    return metrics


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('workspace',type=Path)
    cli.add_argument('destination',type=Path)
    args=cli.parse_args()
    ws=args.workspace.resolve()
    dest=args.destination.resolve()
    step,=ws.glob('*_timing_optimization_sizer')
    layout=step/'data/to/sizer_setup.def.gz'
    netlist=step/'data/to/sizer_setup.v.gz'
    if not layout.is_file() or not netlist.is_file():
        sys.exit('Missing legalized Sizer setup export')
    dest.mkdir()
    history={}
    sources=[layout,netlist]
    targets={}
    for stage in ('initial','seed','trim'):
        path=dest/stage
        history[stage]=run_stage(path,step/'script',layout,netlist,targets)
        if targets:
            layout,netlist=path/'eco.def',path/'eco.v'
        if stage!='trim':
            targets=plan('seed' if stage=='initial' else 'trim',violations(path/'min.rpt'),violations(path/'fast.rpt'))
    (dest/'metrics.json').write_text(json.dumps(history,indent=2)+'\n')
    if layout.suffix!='.def':
        sys.exit('No ECO performed')
    bind(ws.parent,dest,layout,netlist,sources)
    if any(history['trim'][f'worst slack_{kind}'] < 0 for kind in ('min','max')):
        sys.exit('Estimated slack still negative. Diagnostic routing project prepared.')


if __name__=='__main__':
    main()

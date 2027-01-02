#!/usr/bin/env python3
"""Audit BKIN through the final MacroTop netlist after corners.sh, in ns."""
import argparse
import os
from pathlib import Path
import re
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('workspace', type=Path)
parser.add_argument('--limit-ns', type=float, help='optional allocated digital delay budget')
args = parser.parse_args()
if args.limit_ns is not None and not 0 < args.limit_ns < float('inf'):
    parser.error('expected a finite positive budget')
project = args.workspace.resolve()
pins = (0, 1, *range(14, 28), *range(31, 55))
expected = {f'{port}[{i}]' for i in pins for port in ('io_out', 'io_oe')}
netlist = project / 'corners.v'
if not netlist.is_file():
    parser.error('run mpc/corners.sh on the repaired workspace first')
worst = 0.0
for corner in ('ss', 'ff'):
    env = dict(os.environ, CORNER=corner, NETLIST=str(netlist), BKIN_AUDIT='1')
    log = project / f'bkin-{corner}.log'
    with log.open('w') as report:
        subprocess.run(['sta', '-no_init', '-exit', 'mpc/sta.tcl'], env=env,
                       cwd=Path(__file__).resolve().parents[1], stdout=report,
                       stderr=subprocess.STDOUT, check=True)
    text = log.read_text()
    if 'Error:' in text:
        raise SystemExit(f'OpenSTA error, see {log}')
    delays = {}
    for block in text.split('\nBKIN ')[1:]:
        header, path = block.split('\n', 1)
        pin, external = header.split(' input_max=')
        arrival = re.search(r'^\s*([0-9.]+)\s+data arrival time', path, re.M)
        if not arrival or f'Endpoint: {pin} ' not in path or 'Startpoint: io_in[28] ' not in path:
            raise SystemExit(f'missing path to {pin}, see {log}')
        delays[pin] = float(arrival[1]) - float(external)
    if delays.keys() != expected or min(delays.values()) <= 0:
        raise SystemExit(f'incomplete BKIN report, see {log}')
    print(f'{corner} BKIN pin     data_ns    oe_ns')
    for i in pins:
        print(f"{i:11} {delays[f'io_out[{i}]']:11.4f} {delays[f'io_oe[{i}]']:8.4f}")
    worst = max(worst, max(delays.values()))
print(f'Worst digital path {worst:.4f} ns, excluding Frame/PAD/board and routed parasitics')
if args.limit_ns is None:
    print('Measurement only, no allocated shutdown limit supplied')
elif worst > args.limit_ns:
    raise SystemExit(f'BKIN exceeds {args.limit_ns} ns')

"""Summarize OpenSTA limit checks and selected clock latency after extraction."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import sys


def parse(log):
    text = log.read_text()
    if 'hold skew' not in text or re.search('^Error', text, re.M):
        raise ValueError(f'Incomplete clock report in {log.name}')
    groups = re.split(r'^(max slew|max capacitance|min pulse width|min period)$', text, flags=re.M)
    limits = {groups[i]: groups[i+1].count('(VIOLATED)') for i in range(1, len(groups), 2)}
    if sum(limits.values()) != text.count('(VIOLATED)'):
        raise ValueError(f'Unknown check type in {log.name}')
    section = text.split('Clock selected\n', 1)[1].split('\nClock ')[0]
    rise, fall = re.findall(r'([.\d]+) skew', section)
    pins = re.findall(r'network latency (\S+)', section)
    return dict(violations=limits, selected_latency_spread_ns=dict(rise=float(rise),fall=float(fall)),
                first_rise_pin=pins[0], last_rise_pin=pins[1])


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('workspace', type=Path)
    cli.add_argument('--load-pf', default='7')
    args = cli.parse_args()
    root = args.workspace/'sta-modes'
    source = root/f'extracted-{args.load_pf}'
    checks = root/f'electrical-{args.load_pf}'
    if (source/'mapped.v').read_bytes() != (checks/'mapped.v').read_bytes():
        sys.exit('Electrical and timing runs used different netlists')
    expected = {p.stem for p in source.glob('*.log')}
    rows = {p.stem:parse(p) for p in sorted(checks.glob('*.log'))}
    if len(rows)!=26 or set(rows)!=expected:
        sys.exit('Expected both modes across the same 13 corners')
    digest = hashlib.sha256((checks/'mapped.v').read_bytes()).hexdigest()
    print(json.dumps(dict(netlist_sha256=digest,load_pf=float(args.load_pf),corners=rows),indent=2))
    if any(sum(row['violations'].values()) for row in rows.values()):
        sys.exit('Electrical violations remain')
    if max(max(row['selected_latency_spread_ns'].values()) for row in rows.values())>0.08:
        sys.exit('Selected clock latency spread exceeds 80 ps')


if __name__=='__main__':
    main()

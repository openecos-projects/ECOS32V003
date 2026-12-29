"""Insert a delay only on FF-corner short endpoints in ECC's mapped hierarchy."""
from pathlib import Path
import re
import sys

src, report, dest = map(Path, sys.argv[1:])
log = report.read_text()
if 'Error:' in log or 'slack (' not in log:
    raise ValueError('incomplete OpenSTA report')
short = set(re.findall(r'^(\S+/(?:D|E)) \((?:DFF|CKGT)\w+\) +[-.0-9]+ +[-.0-9]+ +[-.0-9]+ \((?:MET|VIOLATED)\)$', log, re.M))
print('FF short endpoints', len(short))
target = None
lines = []
index = 0
for line in src.read_text().splitlines():
    if line.startswith('module '):
        module = line.split()[1].split('(')[0]
        prefix = '' if module == 'MacroTop' else module.split('$MacroTop.')[1] + '/'
        target = None
    if line.startswith(('  DFF', '  CKGT')):
        typ, name, _ = line.split()
        pin = 'D' if typ.startswith('DFF') else 'E'
        path = prefix + name.lstrip('\\') + '/' + pin
        target = None
        if path in short:
            short.remove(path)
            index += 1
            target = '    .' + pin + '('
            before = len(lines)
    if target and line.startswith(target):
        net, tail = line[len(target):].split(')')
        wire = f'mpc_min_{index}'
        lines.insert(before, f'  wire {wire};\n  DEL2X1_9TSVT mpc_min_cell_{index} (.A({net}), .Y({wire}));')
        line = target + wire + ')' + tail
        target = None
    if line == '  );' and target:
        raise ValueError(path)
    lines.append(line)
if short:
    raise ValueError(sorted(short)[:5])
dest.write_text('\n'.join(lines) + '\n')

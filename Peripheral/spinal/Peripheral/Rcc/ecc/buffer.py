"""Apply output drivers to an isolated measurement copy, preserving all public port names."""
from pathlib import Path
import sys, re
rtl = Path(sys.argv[1])
header, body = rtl.read_text().split(');', 1)
ports = re.findall(r'^  (input|output)\s+(?:wire|reg)\s*(\[\d+:0\])?\s+(\w+)', header, re.M)
assert len(ports) == len(re.findall(r'^  (?:input|output)\s',header,re.M)) > 0
lines = [header.replace('output reg ', 'output wire') + ');']
connections = []
for direction, width, name in ports:
    wire = name
    if direction == 'output' and name not in ('clocks', 'systemResetn'):
        wire = 'internal_' + name
        lines.append(f'  wire {width} {wire};')
        lines.append(f'  wire {width} delay_{name};')
        for i in range(int(width[1:-3])+1 if width else 1):
            sel = f'[{i}]' if width else ''
            lines.append(f'  DEL4X1_9TSVT min_{name}_{i}(.A({wire}{sel}),.Y(delay_{name}{sel}));')
            lines.append(f'  BUFX8_9TSVT drv_{name}_{i}(.A(delay_{name}{sel}),.Y({name}{sel}));')
    connections.append(f'.{name}({wire})')
lines.append('  RccCore core(\n    '+',\n    '.join(connections)+'\n  );\nendmodule')
lines.append(header.replace('module AxiLite4Rcc (','module RccCore (')+');'+body)
rtl.write_text('\n'.join(lines))

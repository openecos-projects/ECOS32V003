"""Create a separate ICS55 synthesis input with SRAM hold cells and output drivers."""
import re
import sys
from pathlib import Path

rtl, macro_map = map(Path, sys.argv[1:])
text = rtl.read_text()
for depth, wrapper in [(2048, 'hold8'), (3072, 'hold12')]:
    token = f'ics55_ecos_sram_{depth}x32_m8 ram ('
    if text.count(token) != 1:
        raise ValueError(f'Expected one {token}')
    text = text.replace(token, wrapper + ' ram (')
# Keep the public pin names. Isolate external loads at this measurement boundary only.
header, body = text.split(');', 1)
ports = re.findall(r'^  (input|output)\s+wire\s*(\[\d+:0\])?\s+(\w+)',header,re.M)
if not ports or len(ports) != len(re.findall(r'^  (?:input|output)\s',header,re.M)):
    raise ValueError('Unexpected Spinal top port format')
lines = [header + ');']
connections=[]
for direction, width, name in ports:
    wire = name
    if direction == 'output':
        wire='internal_'+name
        lines.append(f'  wire {width} {wire};')
        count=int(width[1:-3])+1 if width else 1
        for i in range(count):
            suffix=f'[{i}]' if width else ''
            lines.append(f'  BUFX8_9TSVT buf_{name}_{i}(.A({wire}{suffix}), .Y({name}{suffix}));')
    connections.append(f'.{name}({wire})')
lines.append('  DmaSubsystemCore subsystem(\n    '+',\n    '.join(connections)+'\n  );\nendmodule')
lines.append(header.replace('module DmaSubsystem (','module DmaSubsystemCore (')+');'+body)
lines.append(macro_map.read_text().replace('_TECHMAP_REPLACE_', 'macro_inst'))
rtl.write_text('\n'.join(lines))

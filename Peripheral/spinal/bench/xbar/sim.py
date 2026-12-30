"""Generate pin adapters from Spinal's flattened ports and run identical test vectors."""
from pathlib import Path
import re
import subprocess
import sys

here = Path(__file__).resolve().parent
out = here.parents[1] / 'target/xbar'
macro = 'ics55_ecos_sram_512x32_m4'
sram = here.parents[3] / 'Ecosip' / macro / 'verilog' / (macro + '.v')
production = '--production' in sys.argv or '--mapped' in sys.argv
if production:
    out = here.parents[1] / 'target/fabric'
    out.mkdir(parents=True, exist_ok=True)
    tops = ('SystemFabric', 'MemoryFabric')
else:
    tops = ('Single4', 'Single5', 'FactoryDefault', 'FactoryOne', 'FactoryFast', 'Compact',
            'FactoryFastSystem', 'CompactSystem')
for top in tops:
    rtl = (here.parents[3] / 'verilog' if production else out) / (top + '.v')
    ports = []
    declarations = {}
    for line in rtl.read_text().split(');', 1)[0].splitlines():
        m = re.search(r'(input|output)\s+(?:wire|reg)\s+(\[\d+:0\])?\s*([ms])_(\d+)_(\w+)', line)
        if not m:
            continue
        direction, width, side, idx, suffix = m.groups()
        name = side + '_' + suffix.replace('payload_', '')
        pin = f'{side}_{idx}_{suffix}'
        signal = f'{name}[{idx}]'
        if side == 's' and top == 'MemoryFabric':
            signal = (str(int(width[1:].split(':')[0])+1 if width else 1) + "'b0") if direction == 'input' else ''
        elif side == 'm' and suffix.endswith('_id'):
            signal = "1'b0" if direction == 'input' else ''
        else:
            decl = 'reg' if direction == 'input' and side == 'm' else 'wire'
            declarations[name] = f'{decl} {width or ""} {name} [0:{"M" if side == "m" else "S"}-1];'
        ports.append(f'.{pin}({signal})')
    extra = ['-DCONNECTED', sram] if top.endswith('System') else []
    count = {'Single4':145, 'Single5':174, 'MemoryFabric':108, 'SystemFabric':166}.get(top, 50 if extra else 195)
    assert len(ports) == count
    if production:
        extra.append('-DPRODUCTION')
        if top == 'MemoryFabric':
            extra.append('-DCONNECTED')
            for depth in (2048, 3072):
                name = f'ics55_ecos_sram_{depth}x32_m8'
                extra.append(here.parents[3] / 'Ecosip' / name / 'verilog' / (name + '.v'))
        if '--mapped' in sys.argv:
            rtl = out / (top + '.net.v')
            extra.append(out / 'models.v')
    adapter = '\n'.join(declarations.values()) + f'\n{top} dut(.clk(clk),.resetn(resetn),\n' + ',\n'.join(ports) + ');\n'
    (out / 'pins.svh').write_text(adapter)
    print(top, flush=True)
    subprocess.run(['iverilog','-g2012','-I',out,'-s','tb',f'-DHOSTS={1 if top.startswith("Single") else 2}',
                    f'-DTARGETS={4 if production or top=="Single4" else 5}','-o',out / 'sim',here / 'test.sv',rtl,*extra],check=True)
    subprocess.run(['vvp',out / 'sim'],check=True,timeout=120)

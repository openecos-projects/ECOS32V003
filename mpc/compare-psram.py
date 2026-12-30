"""Compare two 100 MHz ECC experiments and the matching CPU regression logs."""
import argparse
import hashlib
import json
from pathlib import Path
import re


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def load(project):
    feature = project / 'default/01_synthesis_yosys/feature'
    stats = json.loads((feature / 'synthesis_stat.json').read_text())
    design = stats['design']
    types = design['num_cells_by_type']
    memories = {k: v for k, v in types.items() if k.startswith('ics55_ecos_')}
    require(memories == {'ics55_ecos_rom_1024x32_m8_b1': 1, 'ics55_ecos_sram_2048x32_m8': 1,
                         'ics55_ecos_sram_3072x32_m8': 1}, f'{project}: unexpected memory configuration')
    cells = sum(v for k, v in types.items() if '_9T' in k)
    require(cells + 3 == design['num_cells'], f'{project}: unknown cell types')
    post = feature / 'post_synthesis'
    power = json.loads((post / 'power_summary.json').read_text())
    qor = json.loads((post / 'qor_summary.json').read_text())
    return stats['creator'], {
        'area_um2': design['area'], 'standard_cells': cells,
        'setup_ns': qor['summary']['setup']['wns'], 'hold_ns': qor['summary']['hold']['wns'],
        'electrical_violations': qor['design_statistics']['tdrc'],
        'internal_uW': power['internal_uw'], 'switching_uW': power['switching_uw'],
        'leakage_uW': power['leakage_uw'],
        'total_uW': sum(power[k] for k in ('internal_uw','switching_uw','leakage_uw')),
    }


def performance(path):
    rows = {}
    for line in path.read_text().splitlines():
        if line.startswith('Running SocWriteStall '):
            break  # Supplemental watchdog fault injection follows the six baseline runs.
        if line.startswith('Running Soc'):
            key = line.split(' (')[0]
            rows[key] = []
        elif line.startswith(('M2M first AR', 'PASS uncached XIP', 'PASS Soc Darch', 'PASS dual host')):
            rows[key].append(line)
    require(len(rows) == 6 and all(len(row) == 3 for row in rows.values()), f'{path}: incomplete firmware tests')
    return rows


parser = argparse.ArgumentParser(description=__doc__)
for arg in ('with_raw','with_fixed','without_raw','without_fixed','with_log','without_log'):
    parser.add_argument(arg, type=Path)
a = parser.parse_args()
for on,off in ((a.with_raw,a.without_raw),(a.with_fixed,a.without_fixed)):
    for file in ('timing.tcl','ecc.toml','rtl/cpu.v'):
        require((on/file).read_bytes()==(off/file).read_bytes(), f'configuration mismatch: {file}')
    for project,expected in ((on,True),(off,False)):
        present = bool(re.search(r'\bAxiPsram\b', (project/'rtl/Soc.v').read_text()))
        require(present == expected, f'{project}: unexpected PSRAM configuration')
require(performance(a.with_log) == performance(a.without_log), 'firmware cycle counts or coverage changed')
sdc=(a.with_raw/'timing.tcl').read_bytes()
require(b'-period 10.0 ' in sdc and sdc==(a.with_fixed/'timing.tcl').read_bytes(), 'expected same 10 ns SDC')
print('SDC SHA-256', hashlib.sha256(sdc).hexdigest())
for stage,on,off in (('raw',a.with_raw,a.without_raw),('fixed',a.with_fixed,a.without_fixed)):
    tool, x = load(on)
    other, y = load(off)
    require(tool == other, 'synthesis tool version mismatch')
    print(stage,tool)
    print(f'{"metric":26} {"with":>14} {"without":>14} {"delta":>14}')
    for k in x:
        print(f'{k:26} {x[k]:14.4f} {y[k]:14.4f} {y[k]-x[k]:+14.4f}')
print('Identical firmware results for both configurations')
for key,lines in performance(a.without_log).items():
    print(key, *lines, sep='\n')

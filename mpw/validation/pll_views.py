"""Check the specific view formats shipped with PLL_V02p2."""
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
rails = 'AVDD AVSS DVDD DVSS DVDD_DRV DVSS_DRV'.split()
ports = {name: 'inout' for name in rails}
ports.update(dict.fromkeys('EN BP N SELECT OD REFCLK'.split(), 'input'))
ports.update(dict.fromkeys('CKOUT1 CKOUT2 CKTST'.split(), 'output'))
widths = {'N': 8, 'OD': 2}
bits = {bit: direction for name, direction in ports.items()
        for bit in ([f'{name}[{i}]' for i in range(widths[name])] if name in widths else [name])}


def check(actual, expected):
    if actual != expected:
        raise SystemExit(f'{path}: got {actual!r}, expected {expected!r}')


def one(pattern, text):
    matches = re.findall(pattern, text, re.M)
    if len(matches) != 1:
        sys.exit(f'{path}: expected one match for {pattern}, found {len(matches)}')
    return matches[0]


def unique(pairs):
    result = dict(pairs)
    check(len(result), len(pairs))
    return result


def attr(key, text):
    return one(r'\b' + key + r'\s*:\s*"?([^\s;"]+)', text)


orders = []
for model in ('behavioral', 'blackbox'):
    path = root / f'verilog/PLL_TOP.{model}.v'
    text = path.read_text()
    header = one(r'\bmodule\s+PLL_TOP\s*\(([^)]*)\)\s*;', text)
    decls = re.findall(r'^\s*(input|output|inout)\s+(?:reg\s+)?(\[\d+:\d+\])?\s*(\w+)', text, re.M)
    check(unique([(name, d) for d, _, name in decls]), ports)
    check({name: bus for _, bus, name in decls if bus}, {'N': '[7:0]', 'OD': '[1:0]'})
    order = [name for _, _, name in decls] if model == 'behavioral' else [s.strip() for s in header.split(',')]
    check(sorted(order), sorted(ports))
    orders.append(order)
print(f'Verilog: {len(ports)} ports, {len(bits)} bits, same positional order={orders[0] == orders[1]}')

path = root / 'lef/PLL_TOP.lef'
text = path.read_text()
check(one(r'^MACRO\s+(\w+)', text), 'PLL_TOP')
w, h = map(float, one(r'SIZE\s+(\S+)\s+BY\s+(\S+)', text))
check((w, h), (200, 120))
lef = unique(re.findall(r'\bPIN\s+(\S+)\s+([\s\S]*?)\bEND\s+\1\s', text))
check({k: one(r'DIRECTION\s+(\w+)', v).lower() for k, v in lef.items()}, bits)
for name, body in lef.items():
    use = ('POWER' if 'VDD' in name else 'GROUND') if name in rails else 'SIGNAL'
    check(one(r'USE\s+(\w+)', body), use)
    if name in rails:
        check(one(r'LAYER\s+(\w+)', body), 'MET5')
print('LEF: 200 x 120 um, 23 pins, 3 POWER + 3 GROUND on MET5')

for corner, volts, temp in [('min', 1.32, -40), ('typ', 1.20, 25), ('max', 1.08, 125)]:
    path = root / f'lib/PLL_TOP_{corner}.lib'
    text = re.sub(r'/\*.*?\*/', '', path.read_text(), flags=re.S)
    check(one(r'library\((\w+)\)', text), path.stem)
    check(one(r'cell\((\w+)\)', text), 'PLL_TOP')
    check(float(attr('area', text)), w * h)
    cond = f'ics55_{corner}'
    check(one(r'\boperating_conditions\("(\w+)"\)', text), cond)
    check(attr('default_operating_conditions', text), cond)
    for key, value in [('voltage', volts), ('temperature', temp), ('process', 1)]:
        for prefix in ['', 'nom_']:
            check(float(attr(prefix + key, text)), value)
    buses = unique(re.findall(r'\bbus\((\w+)\)\s*\{([^{}]+)', text))
    check(sorted(buses), sorted(widths))
    for name, body in buses.items():
        check(attr('direction', body), 'input')
        spec = one(r'\btype\s*\(' + attr('bus_type', body) + r'\)\s*\{([^}]+)', text)
        check([attr(k, spec) for k in ('bit_width', 'bit_from', 'bit_to', 'downto')],
              [str(widths[name]), str(widths[name]-1), '0', 'true'])
    pins = unique(re.findall(r'\bpin\(([^)]+)\)\s*\{([^}]*)\}', text))
    directions = {}
    for name, body in pins.items():
        if '[' in name and 'direction' not in body:
            body = buses[name.split('[')[0]]
        directions[name] = attr('direction', body)
    check(directions, bits)
    for group in ('timing', 'pg_pin'):
        check(len(re.findall(r'\b' + group + r'\s*\(', text)), 0)
    print(f'{cond}: {volts:.2f} V {temp} C, 23 pins, 6 supply inouts, pg_pin=0 timing=0')
print('PASS PLL_TOP views')

"""Read-only checks for the specific OpenECOS SRAM view formats."""
from pathlib import Path
from decimal import Decimal
import re


def check(ok, detail):
    if not ok:
        raise ValueError(f'{path}: {detail}')


def one(regex, text):
    hits = re.findall(regex, text, re.M)
    check(len(hits) == 1, (regex, hits[:3]))
    return hits[0]


def attr(text, key):
    return one(r'^\s*' + key + r'\s*:\s*"?([^";\s]+)"?\s*;', text)


def groups(text, kind):
    regex = r'^\s*' + kind + r'\s*\(\s*([^\s)]*)\s*\)\s*\{'
    result = {}
    for match in re.finditer(regex, text, re.M):
        name = match[1]
        check(name not in result, (kind, name))
        level = 1
        for brace in re.compile(r'[{}]').finditer(text, match.end()):
            level += 1 if brace[0] == '{' else -1
            if level == 0:
                result[name] = text[match.end():brace.start()]
                break
        check(level == 0, (kind, name))
    return result


def bits(name, width):
    return [name] if width == 1 else [f'{name}[{i}]' for i in range(width)]


def verilog():
    # Only inspect the public declarations of the functional model.
    lines = []
    with path.open() as stream:
        for line in stream:
            if line.strip().startswith('`protect'):
                break
            lines.append(line)
    text = ''.join(lines)
    name, header = one(r'(?s)\bmodule\s+(\w+)\s*\((.*?)\)\s*;', text)
    header = re.sub(r'`(?:ifdef POWER_PIN|endif)', '', header)
    check(name == macro and sorted(x.strip() for x in header.split(',')) == sorted(ports), 'module ports')
    params = dict(re.findall(r'parameter\s+(\w+)\s*=\s*(\d+)\s*;', text))
    if path.stem == macro:
        for key, value in dict(Words=n, Bits=32, Addr=aw, MarginW=4, Mux=8).items():
            check(params.get(key) == str(value), key)
    if path.stem.endswith('_core'):
        check(int(one(r'reg\s+\[31:0\]\s+MEMORY\s+\[(\d+):0\]', text)) == n-1, 'depth')
    decl = re.findall(r'^\s*(input|output|inout)\s+(?:\[([\w-]+):0\]\s+)?(\w+)\s*;', text, re.M)
    check(len(decl) == len(ports), 'declaration count')
    for direction, msb, pin in decl:
        width = int(params[msb[:-2]]) if msb.endswith('-1') else int(msb or 0)+1
        check(ports[pin] == (direction, width), pin)


def lef():
    text = path.read_text()
    check(one(r'^MACRO (\S+)', text) == macro and f'END {macro}\n' in text, 'macro')
    w, h = one(r'^SIZE ([\d.]+) BY ([\d.]+) ;', text)
    pins = re.findall(r'^PIN (\S+)\s+(.*?)^END \1\s*$', text, re.M | re.S)
    check(sorted(p for p, _ in pins) == sorted(flat), 'LEF pins')
    for p, body in pins:
        check(one(r'DIRECTION (\w+)', body).lower() == flat[p] and 'RECT ' in body, p)
        if p in supplies:
            check(one(r'USE (\w+)', body).lower() == supplies[p], p)
    return Decimal(w)*Decimal(h)


def liberty():
    text = path.read_text()
    check(one(r'^library\((\w+)\)', text) == path.stem, 'library')
    corner = attr(text, 'default_operating_conditions')
    check(path.stem == macro+'_'+corner and corner in corners, corner)
    conditions = groups(text, 'operating_conditions')
    check(list(conditions) == [corner], corner)
    for key, value in zip(('voltage', 'temperature', 'process'), (*corners[corner], '1')):
        check(Decimal(attr(text, 'nom_'+key)) == Decimal(attr(conditions[corner], key)) == Decimal(value), key)
    cells = groups(text, 'cell')
    check(list(cells) == [macro], 'cell')
    cell = cells[macro]
    check(Decimal(attr(cell, 'area')) == area, 'LEF size vs Liberty area')
    memory = groups(cell, 'memory')['']
    check([attr(memory, k) for k in ('type', 'address_width', 'word_width')] == ['ram', str(aw), '32'], 'memory')
    pg = groups(cell, 'pg_pin')
    check(set(pg) == set(supplies), 'supplies')
    for p, kind in supplies.items():
        check(attr(pg[p], 'pg_type') == 'primary_'+kind and attr(pg[p], 'voltage_name') == p, p)
    types = groups(text, 'type')
    buses = groups(cell, 'bus')
    check(set(buses) == {p for p, (_, w) in ports.items() if w > 1}, 'buses')
    for p, body in buses.items():
        direction, width = ports[p]
        t = types[attr(body, 'bus_type')]
        check([attr(t, k) for k in ('bit_width', 'bit_from', 'bit_to', 'downto')] ==
              [str(width), str(width-1), '0', 'true'], p)
        check(attr(body.split('pin(')[0], 'direction') == direction, p)
        check(sorted(groups(body, 'pin')) in (sorted(bits(p, width)), [f'{p}[{width-1}:0]']), p)
    check(attr(groups(buses['Q'], 'memory_read')[''], 'address') == 'A', 'read')
    write = groups(buses['D'], 'memory_write')['']
    check(attr(write, 'address') == 'A' and attr(write, 'clocked_on') == 'CLK', 'write')
    listed = dict.fromkeys(supplies, 'inout')
    for pin, body in groups(cell, 'pin').items():
        base = pin.split('[')[0]
        direction, width = ports[base]
        if 'direction' in body or width == 1:
            check(attr(body, 'direction') == direction, pin)
        for p in bits(base, width) if ':' in pin else [pin]:
            check(p not in listed, p)
            listed[p] = direction
        arcs = re.findall(r'timing_type\s*:\s*"?(\w+)', body)
        if pin == 'CLK':
            check(attr(body, 'clock') == 'true', pin)
            required = {'minimum_period', 'min_pulse_width'}
        else:
            required = {'rising_edge'} if base == 'Q' else {'setup_rising', 'hold_rising'}
        check(required <= set(arcs) and re.findall(r'related_pin\s*:\s*"(\w+)"', body) == ['CLK']*len(arcs), pin)
    check(listed == flat, 'expanded pins')
    print('  PASS', corner)
    return corner


supplies = {'VDD': 'power', 'VSS': 'ground'}
corners = {}
for prefix, voltage, suffix in [('ff', '1.32', 'min'), ('ss', '1.08', 'max'), ('tt', '1.2', 'typ')]:
    for temp in (25, 85) if prefix == 'tt' else (-40, 0, 125):
        tag = prefix + voltage.replace('.', 'p') + 'v' + str(temp).replace('-', 'm') + 'cc' + suffix
        corners[tag] = (voltage, temp)

for n in (2048, 3072):
    aw = (n-1).bit_length()
    macro = f'ics55_ecos_sram_{n}x32_m8'
    root = Path('Ecosip') / macro
    ports = {p: ('input', w) for p, w in dict(A=aw, CLK=1, CEB=1, GWEB=1, WEB=32, D=32, MAR=4, MARE=1).items()}
    ports['Q'] = ('output', 32)
    ports.update(dict.fromkeys(supplies, ('inout', 1)))
    flat = {p: direction for name, (direction, width) in ports.items() for p in bits(name, width)}
    for suffix in ('.v', '_stub.v', '_core.v'):
        path = root / 'verilog' / (macro+suffix)
        verilog()
    path = root / 'lef' / (macro+'.lef')
    area = lef()
    print(macro, 'Verilog/LEF PASS pins including supplies:', len(flat))
    seen = []
    for path in sorted((root / 'lib').glob('*.lib')):
        seen.append(liberty())
    check(sorted(seen) == sorted(corners), 'missing or repeated corner')

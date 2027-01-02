#!/usr/bin/env python3
"""Read-only ICS55 MPW post_floorplan DEF audit. See audit.md for scope."""
import argparse
import csv
from decimal import Decimal
from pathlib import Path
import gzip
import json
import re
import sys
import zlib
from collections import Counter, defaultdict
from itertools import combinations

# Dimensions in nm. All geometry comparisons use integer DBU * 1000.
MACROS = {
    'PLL_TOP': (200000, 120000),
    'ics55_ecos_sram_2048x32_m8': (303415, 148555),
    'ics55_ecos_sram_3072x32_m8': (303415, 213555),
    'ics55_ecos_rom_1024x32_m8_b1': (162680, 50985),
}
SIGNALS = ('PDBSDU', 'PDISDU', 'POSCXFR')
PORTS = {f'gpio[{i}]': 'GPIO' for i in range(40)}
PORTS.update({f'flash_dq[{i}]': 'QSPI' for i in range(4)})
PORTS.update(flash_sck='QSPI', flash_csn='QSPI', spi1_csn='CS', spi2_csn='CS')
PORTS.update({p: p.upper() for p in 'boot0 tamper bkin clkin lsi por_n nrst_n pll_mode'.split()})
SUPPLY = {'PVDD1': 'VDD', 'PVSS1': 'VSS', 'PVDD2': 'VDDIO', 'PVSS2': 'VSSIO'}
IO_PINS = {'VDD': 'VDD', 'VSS': 'VSS', 'VDDD': 'VDDIO', 'VSSD': 'VSSIO', 'POC': 'POC'}
PLL_PINS = {p: ('VDD' if 'VDD' in p else 'VSS')
            for p in 'AVDD DVDD DVDD_DRV AVSS DVSS DVSS_DRV'.split()}
DEPTH = 119500
WIDTH = dict.fromkeys((*SIGNALS, *SUPPLY, 'PVDDPOC'), 30000)
WIDTH.update(POSCXFR=60000, PCORNER=DEPTH, PFILL10=10000, PFILL5=5000,
             PFILL2=2000, PFILL1=1000, PFILL01=100, PFILL001=10, PFILL0005=5, PFILL0001=1)
SIDES = ('S', 'N', 'W', 'E')
PLACE = re.compile(r'\+\s*(?:FIXED|PLACED|COVER)\s*\(\s*(-?\d+)\s+(-?\d+)\s*\)\s*(F?[NSEW])\b')
PAIR = re.compile(r'\(\s*([^()\s]+)\s+([^()\s]+)\s*\)')
POINT = re.compile(r'\(\s*(-?\d+|\*)\s+(-?\d+|\*)(?:\s+-?\d+)?\s*\)')
PATH = re.compile(r'(?:\+\s*(?:ROUTED|FIXED|COVER|SHIELD\s+\S+)|\bNEW)\s+(\S+)\s+(\d+)\b')


def statements(stream):
    """ECC emits END markers without a semicolon. Buffer at most one record."""
    pending = []
    for line in stream:
        line = line.partition('#')[0].strip()
        if not line:
            continue
        if line.startswith('END '):
            if pending:
                raise ValueError('missing semicolon before ' + line)
            yield ' '.join(line.rstrip(';').split())
            continue
        parts = line.split(';')
        for part in parts[:-1]:
            pending.append(part)
            text = ' '.join(pending).strip()
            if text:
                yield text
            pending.clear()
        if parts[-1]:
            pending.append(parts[-1])
    if pending:
        raise ValueError('unterminated DEF statement')


def geometry(record):
    layers, vias, stripes, contacts = Counter(), Counter(), [], set()
    paths = list(PATH.finditer(record))
    for i, path in enumerate(paths):
        layer, width = path.groups()
        body = record[path.end():paths[i+1].start() if i+1 < len(paths) else None]
        body = re.split(r'\+\s*(?:USE|SOURCE|PROPERTY|RECT|POLYGON|VOLTAGE|WEIGHT)\b', body, maxsplit=1)[0]
        prev = None
        for point in POINT.finditer(body):
            if prev is None and '*' in point.groups():
                raise ValueError('relative coordinate without starting point')
            xy = tuple(prev[k] if v == '*' else int(v) for k, v in enumerate(point.groups()))
            if prev and xy != prev and int(width):
                layers[layer] += 1
                if layer == 'RDL' and prev[1] == xy[1]:
                    stripes.append((min(prev[0], xy[0]), max(prev[0], xy[0]), xy[1]))
            via = re.match(r'\s*(?:MASK\s+\d+\s+)?([A-Za-z_]\w*)', body[point.end():])
            if via and via[1] not in ('MASK', 'STYLE', 'TAPER', 'TAPERRULE'):
                vias[via[1]] += 1
                if layer in ('RDL', 'T4M2') and via[1].startswith('RV_'):
                    contacts.add(xy)
            prev = xy
    rects = Counter()
    for rect in re.finditer(r'\+\s*RECT\s+(\S+)[^()]*\(\s*(-?\d+)\s+(-?\d+)\s*\)\s*\(\s*(-?\d+)\s+(-?\d+)\s*\)', record):
        layer, x, y, u, v = rect.groups()
        if int(x) != int(u) and int(y) != int(v):
            rects[layer] += 1
    missing = [s for s in stripes if not any(y == s[2] and s[0] <= x <= s[1] for x, y in contacts)]
    return dict(segments=layers, rectangles=rects, vias=vias, horizontal_rdl=len(stripes),
                rdl_without_rv_dbu=missing)


def parse(stream, errors):
    units = die = section = None
    cells, nets, counts = {}, {}, {}
    links, labels, ordinary = defaultdict(set), defaultdict(set), defaultdict(set)
    ended = False
    for text in statements(stream):
        if ended:
            raise ValueError('data after END DESIGN')
        if text == 'END DESIGN':
            ended = True
        elif section:
            if text == 'END ' + section:
                if seen != counts[section]:
                    errors['format'].append(f'{section}: {seen} records, declared {counts[section]}')
                section = None
                continue
            fields = text.split(None, 3)
            if len(fields) < 2 or fields[0] != '-':
                raise ValueError('invalid record in ' + section)
            seen += 1
            name = fields[1]
            if section == 'COMPONENTS':
                if len(fields) < 3:
                    raise ValueError('missing master for ' + name)
                master = fields[2]
                if master in WIDTH or master in MACROS:
                    if name in cells:
                        errors['format'].append('duplicate instance ' + name)
                    cells[name] = master, PLACE.search(text)
                elif master.startswith(('PFILL', 'PVDD', 'PVSS', 'ics55_ecos_', 'PLL_', 'PANA', 'POSCX', 'PCUT')):
                    errors['inventory'].append(f'unknown master {name} {master}')
            else:
                header = text.partition('+')[0]
                if section == 'NETS':
                    if any(s in header for s in ('PAD', 'XIN', 'VDD', 'VSS', 'POC')):
                        pairs = PAIR.findall(header)
                        ports = {p for inst, p in pairs if inst == 'PIN'}
                        for inst, pin in pairs:
                            if inst == 'PIN':
                                continue
                            if pin in IO_PINS or pin in PLL_PINS:
                                ordinary[inst, pin].add(name)
                            if pin in ('PAD', 'XIN'):
                                for port in ports or {name}:
                                    port = re.sub(r'^(gpio|flash_dq)_(\d+)$', r'\1[\2]', port.replace('\\', '').lower())
                                    labels[inst].add((pin, port))
                else:
                    if name in nets:
                        errors['format'].append('duplicate special net ' + name)
                    pairs = PAIR.findall(header)
                    for inst, pin in pairs:
                        links[inst, pin].add(name)
                    nets[name] = dict(connections=len(pairs), **geometry(text))
        elif match := re.fullmatch(r'(COMPONENTS|SPECIALNETS|NETS)\s+(\d+)', text):
            section = match[1]
            if section in counts:
                raise ValueError('duplicate ' + section)
            counts[section], seen = int(match[2]), 0
        elif text.startswith('UNITS '):
            if not re.fullmatch(r'UNITS\s+DISTANCE\s+MICRONS\s+[1-9]\d*', text):
                raise ValueError('invalid UNITS')
            units = int(text.split()[-1])
        elif text.startswith('DIEAREA'):
            if not re.fullmatch(r'DIEAREA\s*(?:\(\s*-?\d+\s+-?\d+\s*\)\s*){2}', text):
                raise ValueError('expected rectangular DIEAREA')
            die = tuple(int(n)*1000 for n in re.findall(r'-?\d+', text))
    if section or not ended:
        raise ValueError('incomplete DEF, missing END ' + (section or 'DESIGN'))
    if not units or not die or die[0] >= die[2] or die[1] >= die[3]:
        raise ValueError('missing or invalid UNITS / DIEAREA')
    for key in ('COMPONENTS', 'SPECIALNETS'):
        if key not in counts:
            errors['format'].append('missing ' + key)
    return units, die, cells, nets, links, labels, ordinary


def audit(stream, lef=None, bond=None):
    errors = defaultdict(list)
    units, die, cells, nets, links, labels, ordinary = parse(stream, errors)
    left, bottom, right, top = die
    depth = DEPTH * units

    def um(value):
        return value / (units * 1000)

    def box_um(box):
        return list(map(um, box))

    def check_pins(name, expected, category):
        result = {}
        for pin, rail in expected.items():
            actual = links.get((name, pin), set()) | links.get(('*', pin), set())
            result[pin] = sorted(actual)
            other = ordinary.get((name, pin), set()) - {rail}
            if other:
                errors['ordinary_net_conflict'].append([name, pin, sorted(other)])
            if actual != {rail}:
                errors[category].append(f'{name}.{pin} expected {rail}, got {sorted(actual)}')
        return result

    boxes, macros, io, roles, signals = {}, {}, Counter(), Counter(), {}
    corners = Counter()
    spans = {side: [] for side in SIDES}
    inventory = Counter(master for master, _ in cells.values())
    for master in (*MACROS, 'PVDDPOC', 'PCORNER'):
        expected = 4 if master == 'PCORNER' else 1
        if inventory[master] != expected:
            errors['inventory'].append(f'{master} expected {expected}, got {inventory[master]}')
    for name, (master, placement) in cells.items():
        if master in MACROS:
            w, h = MACROS[master]
            pins = PLL_PINS if master == 'PLL_TOP' else {'VDD': 'VDD', 'VSS': 'VSS'}
            macros[name] = dict(master=master, pins=check_pins(name, pins, 'macro_pins'))
        else:
            io[master] += 1
            w, h = WIDTH[master], DEPTH
            if master == 'PFILL2':
                errors['poc'].append(name + ' PFILL2 incomplete POC coverage')
            if master in SIGNALS:
                pads = sorted(labels.get(name, ()))
                names = [port for _, port in pads]
                role = PORTS.get(names[0], 'unknown') if len(names) == 1 else 'unknown'
                roles[role] += 1
                signals[name] = dict(ports=names, role=role, master=master)
                expected = 'PDBSDU' if role in ('GPIO', 'QSPI') else 'PDISDU'
                if role == 'CLKIN':
                    expected = 'POSCXFR'
                if role == 'unknown':
                    errors['signals'].append(f'{name} unresolved pad {pads}')
                elif master != expected or pads[0][0] != ('XIN' if role == 'CLKIN' else 'PAD'):
                    errors['signals'].append(f'{name} {pads} expected {expected}, got {master}')
            check_pins(name, IO_PINS, 'io_pins')
        if not placement:
            errors['unplaced'].append(name)
            continue
        x, y, orient = placement.groups()
        x, y = int(x)*1000, int(y)*1000
        if orient[-1] in 'EW':
            w, h = h, w
        box = x, y, x + w*units, y + h*units
        _, _, r, t = box
        boxes[name] = box
        if x < left or y < bottom or r > right or t > top:
            errors['bounds'].append([name, box_um(box)])
        if master in MACROS:
            macros[name].update(bbox_um=box_um(box), orientation=orient)
        elif master == 'PCORNER':
            corners[x, y] += 1
        else:
            horizontal = orient[-1] in 'NS'
            distance = (abs(y-bottom), abs(top-t)) if horizontal else (abs(x-left), abs(right-r))
            side = ('SN' if horizontal else 'WE')[distance.index(min(distance))]
            if min(distance):
                errors['off_edge'].append([side, name, box_um(box)])
                continue
            a, b = (x, r) if horizontal else (y, t)
            spans[side].append((a, b, name, master))

    for x in (left, right-depth):
        for y in (bottom, top-depth):
            if corners[x, y] != 1:
                errors['corners'].append([um(x), um(y), corners[x, y]])
    for a, b in combinations(macros, 2):
        if a in boxes and b in boxes and intersects(boxes[a], boxes[b]):
            errors['macro_overlap'].append([a, b])
    for a in sorted(macros.keys() & boxes.keys()):
        for b in sorted(boxes.keys() - macros.keys()):
            if intersects(boxes[a], boxes[b]):
                errors['macro_io_overlap'].append([a, b])

    if sum(roles.values()) != 56:
        errors['signals'].append(f'expected 56, got {sum(roles.values())}')
    uses = Counter(p for s in signals.values() for p in s['ports'])
    for port in PORTS:
        if uses[port] != 1:
            errors['signals'].append(f'{port} used by {uses[port]} pads')

    sides = {}
    for side, intervals in spans.items():
        lo, hi = (left, right) if side in 'SN' else (bottom, top)
        cursor, stop = lo + depth, hi - depth
        counts = Counter(item[3] for item in intervals)
        supply = {k: counts[k] for k in SUPPLY}
        if not min(supply.values()) or len(set(supply.values())) != 1:
            errors['supply_groups'].append([side, supply])
        for kind in SUPPLY:
            positions = sorted(a for a, _, _, k in intervals if k == kind)
            for a, b in zip(positions, positions[1:]):
                if b - a > 1000000 * units:
                    errors['supply_spacing_um'].append([side, kind, um(a), um(b)])
        sides[side] = dict(supply=supply, poc=counts['PVDDPOC'],
                           fillers=sum(n for k, n in counts.items() if k.startswith('PFILL')),
                           signals=sum(counts[k] for k in SIGNALS), masters=counts)
        for a, b, name, _ in sorted(intervals):
            if a > cursor:
                errors['gaps_um'].append([side, um(cursor), um(a), um(a-cursor)])
            elif a < cursor:
                errors['ring_overlap'].append([side, name, um(a), um(min(b, cursor))])
            cursor = max(cursor, b)
        if cursor < stop:
            errors['gaps_um'].append([side, um(cursor), um(stop), um(stop-cursor)])
        elif cursor > stop:
            errors['ring_overlap'].append([side, 'corner', um(stop), um(cursor)])

    checked = {}
    if lef:
        from contacts import check_ring
        checked = check_ring(links, boxes, cells, WIDTH, IO_PINS, lef, errors)
    if bond:
        by_name = {name.replace('\\', ''): name for name in boxes}
        rows = list(csv.DictReader(Path(bond).read_text().splitlines()))
        if [r['lead'] for r in rows] != list(map(str, range(1,81))):
            errors['bond'].append('Expected 80 unique lead numbers in order')
        used = set()
        for row in rows:
            if row['signal'] == 'NC':
                continue
            name = by_name.get(row['instance'])
            # iFP canonicalizes package member names even in file placement.
            if name is None and row['signal'] in SUPPLY.values():
                rail = {'VDDIO':'vddd', 'VSSIO':'vssd'}.get(row['signal'], row['signal'].lower())
                name = by_name.get(f"IO_POWER_{rail}_{row['edge']}_0")
            if name is None or name in used:
                errors['bond'].append(row['instance'])
                continue
            used.add(name)
            x,y,r,t = boxes[name]
            at = {'bottom':(x-left, y-bottom), 'right':(y-bottom, right-r),
                  'top':(right-r, top-t), 'left':(top-t, x-left)}[row['edge']]
            label = labels[name]
            if (at != (Decimal(row['start_um_ccw'])*1000*units,0) or
                row['signal'] not in ({p for _,p in label} or {SUPPLY.get(cells[name][0])})):
                errors['bond'].append(row['instance'])
        if used != {k for k,(master,_) in cells.items() if master in SUPPLY or master in SIGNALS}:
            errors['bond'].append('Bonding inventory differs from DEF')
    for rail in IO_PINS.values():
        if rail not in nets:
            errors['missing_specialnets'].append(rail)
            continue
        net = nets[rail]
        if not (net['segments'] or net['rectangles']):
            if not checked.get(rail):
                errors['no_metal'].append(rail)
        if rail in ('VDD', 'VSS'):
            if not net['horizontal_rdl']:
                errors['no_rdl'].append(rail)
            if net['rdl_without_rv_dbu']:
                errors['rdl_contact'].append(rail)
    return dict(ok=not errors, dbu_per_um=units, die_um=box_um(die),
                size_um=[um(right-left), um(top-bottom)], macros=macros, io=io,
                signal_count=sum(roles.values()), roles=roles, signals=signals, sides=sides,
                ring_contacts=checked, specialnets=nets, defects=errors)


def intersects(a, b):
    return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3]


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('layout', metavar='DEF[.gz]')
    cli.add_argument('--lef', help='check abutted IO metal on the CDG IO LEF')
    cli.add_argument('--bond', help='compare 80-lead plan to physical positions')
    args = cli.parse_args()
    path = args.layout
    try:
        with (gzip.open if path.endswith('.gz') else open)(path, 'rt', encoding='utf-8') as stream:
            report = audit(stream, args.lef, args.bond)
    except (OSError, EOFError, ValueError, zlib.error) as exc:
        print(f'audit: {exc}', file=sys.stderr)
        return 2
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0 if report['ok'] else 1


if __name__ == '__main__':
    sys.exit(main())

"""Place unshaped ChipTop DEF terminals on the existing IO cell metal."""
from decimal import Decimal
import gzip
import re


def pad_rectangles(lef):
    def dbu(value):
        scaled = Decimal(value)*1000
        if scaled != int(scaled):
            raise ValueError('LEF coordinate off the DEF grid')
        return int(scaled)

    text = lef.read_text()
    shapes = {}
    for cell, pin in [('POSCXFR','XIN'), ('PDISDU','PAD'), ('PDBSDU','PAD')]:
        macro, = re.findall(rf'^MACRO {cell}\s+(.*?)^END {cell}\b', text, re.M | re.S)
        size, = re.findall(r'\bSIZE (\S+) BY (\S+)\s*;', macro)
        port, = re.findall(rf'\bPIN {pin}\s+(.*?)END {pin}\b', macro, re.S)
        box, = re.findall(r'\bPORT\s+LAYER MET4\s*;\s*RECT ([\d. ]+)\s*;\s*END', port)
        shapes[cell,pin] = tuple(map(dbu, [*size, *box.split()]))
    return shapes


def place_pins(source, destination, lef):
    shapes = pad_rectangles(lef)
    with gzip.open(source, 'rt') as stream:
        text = stream.read()
    if 'UNITS DISTANCE MICRONS 1000 ;' not in text:
        raise ValueError('Expected 1000 DBU/um')
    cells = {}
    for name, cell, x, y, orient in re.findall(
            r'- (\S+) (POSCXFR|PDISDU|PDBSDU)\s+\+ FIXED \( (\d+) (\d+) \) ([NSEW])\s*;', text):
        cells[name] = cell, int(x), int(y), orient
    terminals = {}
    for net, inst, pin in re.findall(r'^- (\S+) \( PIN \1 \) \( (\S+) (XIN|PAD) \)', text, re.M):
        cell, x, y, orient = cells[inst]
        w,h,l,b,r,t = shapes[cell,pin]
        x1,y1,x2,y2 = {'N':(l,b,r,t), 'S':(w-r,h-t,w-l,h-b),
                       'E':(b,w-r,t,w-l), 'W':(h-t,l,h-b,r)}[orient]
        terminals[net] = (inst, x+x1, y+y1, x2-x1, y2-y1)
    if len(cells)!=56 or len(terminals)!=56 or {v[0] for v in terminals.values()}!=set(cells):
        raise ValueError('Expected one signal port per fixed IO cell')

    def attach(match):
        _,x,y,w,h = terminals.pop(match[2])
        return f'{match[1]}\n  + LAYER MET4 ( 0 0 ) ( {w} {h} )\n  + FIXED ( {x} {y} ) N ;'

    result = re.sub(r'^( *- (\S+) \+ NET \2 \+ DIRECTION (?:INPUT|INOUT|OUTPUT)\s+\+ USE SIGNAL)\s*;',
                    attach, text, flags=re.M)
    if terminals:
        raise ValueError(f'Missing or already shaped terminals: {sorted(terminals)}')
    with gzip.open(destination, 'xt') as stream:
        stream.write(result)

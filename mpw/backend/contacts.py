"""Check same-net MET4 pin abutments at every CDG ring cell boundary."""
from collections import defaultdict
from decimal import Decimal
from pathlib import Path


def shapes(lef, masters, pins):
    rects = defaultdict(list)
    master = pin = layer = None
    for line in Path(lef).read_text().splitlines():
        f = line.split()
        if not f:
            continue
        if f[0] == 'MACRO':
            master, pin = f[1], None
        elif f[0] == 'PIN':
            pin, layer = f[1], None
        elif f[0] in ('END', 'OBS'):
            layer = None
        elif f[0] == 'LAYER':
            layer = f[1]
        elif f[0] == 'RECT' and master in masters and pin in pins and layer == 'MET4':
            rects[master,pin].append(tuple(int(Decimal(n)*1000) for n in f[1:5]))
    return rects


def check_ring(links, boxes, cells, widths, pins, lef, errors):
    rects = shapes(lef, widths, pins)
    sides = {'N':0, 'W':1, 'S':2, 'E':3}
    sequence = []
    for name, box in boxes.items():
        master, placement = cells[name]
        if master not in widths:
            continue
        x,y,r,t = box
        orient = placement[3]
        if orient not in sides:
            errors['orientation'].append(name)
            continue
        sequence.append((sides[orient], (x,y,-r,-t)[sides[orient]], name))
    sequence.sort()
    if not sequence:
        return {}
    count = defaultdict(int)
    # All IO masters face the same direction in LEF. The outgoing edge is
    # local +X. PCORNER turns through 90 degrees, entering on local +Y.
    for a,b in zip(sequence,sequence[1:]+sequence[:1]):
        an,bn = a[2],b[2]
        am,bm = cells[an][0],cells[bn][0]
        ax,ay,ar,at = boxes[an]
        bx,by,br,bt = boxes[bn]
        touches = ((ar==bx and ay==by), (at==by and ar==br),
                   (ax==br and at==bt), (ay==bt and ax==bx))[a[0]]
        if not touches or (a[0]+int(bm=='PCORNER'))%4 != b[0]:
            errors['abutment'].append([an,bn])
            continue
        for pin,rail in pins.items():
            l = [(y,t) for x,y,r,t in rects[am,pin] if r==widths[am]]
            if bm=='PCORNER':
                h = [(x,r) for x,y,r,t in rects[bm,pin] if t==widths[bm]]
            else:
                h = [(y,t) for x,y,r,t in rects[bm,pin] if x==0]
            if all(links[n,pin] | links['*',pin] == {rail} for n in (an,bn)) and any(
                    max(lo,start)<min(hi,end) for lo,hi in l for start,end in h):
                count[rail]+=1
            else:
                errors['abutment'].append([an,bn,pin])
    return {rail: count[rail] if count[rail]==len(sequence) else 0 for rail in pins.values()}

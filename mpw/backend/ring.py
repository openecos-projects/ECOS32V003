"""Provisional 80-lead bonding order and ECC IO ring, bottom left counterclockwise."""
import csv
from pathlib import Path


def generate(directory: Path, side: int):
    ports = [f'gpio[{i}]' for i in range(40)] + [f'flash_dq[{i}]' for i in range(4)] + ['flash_sck','flash_csn']
    inputs = ['spi2_csn','spi1_csn','bkin','tamper','boot0','pll_mode','nrst_n','por_n','lsi']
    supplies = {'VDD':'PVDD1','VSS':'PVSS1','VSSIO':'PVSS2','VDDIO':'PVDD2'}
    edges = {'bottom': ports[:14], 'right': ports[14:28],
             'top': ports[28:36] + ports[40:], 'left': ports[36:40] + inputs + ['clkin']}
    # Keep the six NOR pins adjacent. Use 56 um pitch on the smaller die,
    # with extra clearance next to the 60 um oscillator and the unbonded POC.
    pitch = 56 if side == 1300 else 61
    order, rows = [], []
    for edge, signals in edges.items():
        assert len(signals) == 14
        cursor, index = 119.5, 0
        def fill(until):
            nonlocal cursor, index
            assert until >= cursor
            for width, cell in ((10,'PFILL10'), (1,'PFILL1'), (0.1,'PFILL01')):
                while round(until-cursor, 2) >= width:
                    order.append(f'f_{edge}_{index} {edge} {cursor:.1f} {cell}')
                    cursor = round(cursor + width, 1)
                    index += 1
            assert cursor == until
        rows.append([len(rows)+1, edge, 'NC', '', ''])
        # iFP validates physical power packages in opposite order on right/top.
        power = list(reversed(supplies)) if edge in ('right','top') else list(supplies)
        bonded = signals[:7] + power + signals[7:]
        for i, pin in enumerate(bonded):
            center = side/2 + (i - 8.5)*pitch
            width = 60 if pin == 'clkin' else 30
            start = center-width/2
            if edge == 'bottom' and i == 12:
                order.append(f'poc {edge} {cursor:.1f} PVDDPOC')
                cursor += 30
                # Offset the remaining signals by the POC width less the normal gap.
            if edge == 'bottom' and i >= 12:
                start += max(0, 60-pitch)
            fill(start)
            if pin in supplies:
                inst = f'pg_{edge}_{pin}'
                master = supplies[pin]
            elif pin in inputs:
                inst, master = f'input_bank[{inputs.index(pin)}].pad', ''
            elif pin == 'clkin':
                inst, master = 'p_clk', ''
            else:
                inst, master = f'outputs.port[{ports.index(pin)}].pad', ''
            order.append(f'{inst} {edge} {cursor:.1f} {master}'.rstrip())
            rows.append([len(rows)+1, edge, pin, inst, cursor])
            cursor += width
        rows.append([len(rows)+1, edge, 'NC', '', ''])
        fill(side-119.5)
    assert len(rows) == 80
    with (directory/'bond.csv').open('w',newline='') as f:
        writer=csv.writer(f,lineterminator='\n')
        writer.writerow(('lead','edge','signal','instance','start_um_ccw'))
        writer.writerows(rows)
    (directory/'ring.txt').write_text('\n'.join(order)+'\n')


if __name__ == '__main__':
    import argparse
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('directory', type=Path)
    cli.add_argument('side', type=int, choices=(1300,1400))
    args = cli.parse_args()
    args.directory.mkdir(exist_ok=True, parents=True)
    generate(args.directory, args.side)

"""Bind a matched ECO DEF and netlist to a new ECC project for independent rerouting."""
import argparse
import gzip
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys


def check_masters(layout, netlist):
    # OpenROAD escapes brackets in DEF and escapes the entire Verilog identifier.
    def_cells = {inst.replace('\\', ''): cell for inst, cell in re.findall(
        r'^ +- (\S+) (\w+_9T[LSH]VT) ', layout.read_text(), re.M)}
    verilog_cells = {inst.lstrip('\\'): cell for cell, inst in re.findall(
        r'^ *(\w+_9T[LSH]VT) (\S+) +\(', netlist.read_text(), re.M)}
    if not def_cells or def_cells != verilog_cells:
        mismatches = sorted(k for k in def_cells.keys() | verilog_cells.keys()
                            if def_cells.get(k) != verilog_cells.get(k))
        raise ValueError(f'DEF and Verilog standard cells differ: {mismatches[:5]}')


def bind(project, dest, layout, netlist, sources=()):
    check_masters(layout, netlist)
    for item in ('process', 'rtl', 'bond.csv', 'ring.txt', 'io.json', 'timing.toml'):
        (dest/item).symlink_to(project/item)
    config = (project/'ecc.toml').read_text().splitlines()
    files = [*sources, layout, netlist, dest/'timing.toml', dest/'ecc.toml']
    for key, src in [('def', layout), ('netlist', netlist)]:
        path = dest/f'ChipTop_eco{src.suffix}.gz'
        with src.open('rb') as inp, gzip.open(path, 'xb') as out:
            shutil.copyfileobj(inp, out)
        files.append(path)
        index, = [i for i, line in enumerate(config) if line.startswith(key+'=')]
        config[index] = f'{key}="{path}"'
    audit = Path(__file__).resolve().parents[1]/'backend/audit.py'
    lef = Path(os.environ['ECC_PDK_ROOT'])/'IP/IO/lef/IC055L_GPIO3P3V_CDG_6M.lef'
    with (dest/'audit.json').open('w') as log:
        subprocess.run([sys.executable, '-B', audit, files[-2], '--bond', dest/'bond.csv', '--lef', lef],
                       stdout=log, check=True)
    (dest/'ecc.toml').write_text('\n'.join(config)+'\n')
    (dest/'source.sha256').write_text(''.join(f'{hashlib.sha256(p.read_bytes()).hexdigest()}  {p}\n' for p in files))


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    for name in ('project', 'layout', 'netlist', 'destination'):
        cli.add_argument(name, type=Path)
    args = cli.parse_args()
    args.destination.mkdir()
    bind(args.project.resolve(), args.destination.resolve(), args.layout.resolve(), args.netlist.resolve())

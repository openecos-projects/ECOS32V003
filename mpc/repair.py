"""ICS55 post-map ECO for the ECC/Yosys MacroTop simulation netlist."""
from collections import Counter, defaultdict
import gzip
from pathlib import Path
import re
import sys

source, dest = map(Path, sys.argv[1:])
with gzip.open(source, 'rt') as f:
    text = f.read()
# Each BufferCC port hides two FF loads per bit. Split wide synchronizers
# locally so flattening cannot silently overload a top-level branch.
header, top = text.split('module MacroTop(')

def split_sync(m):
    block = m[0]
    lines = []
    for signal in ('_zz_1', '_zz_2'):
        ref = f'({signal})'
        if block.count(ref) <= 2:
            continue
        chunks = block.split(ref)
        block = chunks[0]
        for i, chunk in enumerate(chunks[1:]):
            net = f'mpc_sync{signal}_{i // 12}'
            if i % 12 == 0:
                lines.append(f'  wire {net};\n  BUFX6_9TLVT b{net} (.A({signal}), .Y({net}));')
            block += f'({net})' + chunk
    return block.replace('  DFF', '\n'.join(lines) + '\n  DFF', 1)

header = re.sub(r'^module .*?^endmodule', split_sync, header, flags=re.M | re.S)
assert 'mpc_eco_' not in text and top.count('endmodule') == 1
# OpenSTA 2.0 cannot parse the concatenation on the LHS of this alias.
top = top.replace('assign { io_oe[7:6], io_oe[3] } = { io_oe[2], io_oe[2], io_oe[2] };',
                  '\n  '.join(f'assign io_oe[{i}] = io_oe[2];' for i in (7, 6, 3)))
top = top.replace('assign { io_out[6], io_out[2] } = { psck, fsck };',
                  'assign io_out[6] = psck;\n  assign io_out[2] = fsck;')
# Separate the four QSPI output enables from the cold-reset tree. OpenSTA 2.0
# also requires scalar assignments instead of Yosys concatenated LHS aliases.
top = top.replace(r'assign { io_oe[7:6], io_oe[3:2] } = { \soc.rcc.resetn , \soc.rcc.resetn , \soc.rcc.resetn , \soc.rcc.resetn  };',
                  '\n  '.join(f'BUFX16_9TLVT oe_drv_{i} (\n    .A(\\soc.rcc.resetn ),\n    .Y(io_oe[{i}])\n  );' for i in (7, 6, 3, 2)))
# Flash-only assembly has exactly two enables on the same cold-reset net.
for cold in (r'\soc.rcc.resetn', r'\soc.iwdg.coldResetn', r'\soc.bkp.coldResetn', r'\soc.rtc.coldResetn'):
    top = top.replace(f'assign io_oe[3:2] = {{ {cold} , {cold}  }};',
                      '\n  '.join(f'BUFX16_9TLVT oe_drv_{i} (\n    .A({cold} ),\n    .Y(io_oe[{i}])\n  );' for i in (3, 2)))
cell = re.compile(r'^  (\S+) +(\S+) +\(\n((?:    \.\w+\(.*\),?\n)+)  \);', re.M)
pin = re.compile(r'\.(\w+)\(([^()]*)\)')
outputs = {'Q', 'Y', 'io_dataOut'}
loads = Counter()
strong = {'clock'}
instances = list(cell.finditer(top))
assert len(instances) == top.count('\n  );') and len(instances) > 40000
for m in instances:
    for port, net in pin.findall(m[3]):
        if port in outputs and re.match(r'(?:CLK)?BUFX|CKGTX', m[1]):
            strong.add(net)
        if port not in outputs and '{' not in net:
            loads[net] += 1

extra = []
changes = Counter()

def buffer(net, kind):
    index = len(extra)
    name = f'mpc_eco_{index}'
    extra.append(f'  wire {name};\n  {kind} mpc_eco_cell_{index} (.A({net}), .Y({name}));')
    changes[kind] += 1
    return name

# Split sinks evenly over equal-depth branches. The actual clock tree must be
# rebuilt and checked with skew and parasitics during physical implementation.
branches = defaultdict(list)
for net, count in loads.items():
    if count <= (28 if net in strong else 14):
        continue
    level = [net]
    while len(level) * 14 < count:
        width = min(len(level) * 14, (count + 13) // 14)
        level = [buffer(level[i % len(level)], 'BUFX6_9TLVT') for i in range(width)]
    branches[net] = level
used = Counter()

def repair(m):
    kind, name, body = m.groups()
    ram = kind.startswith('ics55_ecos_sram_')
    if ram:
        changes['SRAM'] += 1
    # The explicit boot-time clock mux can drive the pad alias directly after
    # flattening. Isolate its load without changing the static clock selection.
    if kind == 'CLKMX2X1_9TSVT' and '.Y(fsck)' in body:
        body = body.replace('.Y(fsck)', '.Y(mpc_eco_sck)')
        extra.append('  wire mpc_eco_sck;\n  BUFX16_9TLVT mpc_eco_sck_driver (.A(mpc_eco_sck), .Y(fsck));')
        changes['sck_driver'] += 1
    if kind.startswith('CKGTX'):
        fanout = loads[dict(pin.findall(body))['Q']]
        if fanout >= 6:
            kind = 'CKGTX4_9TSVT'
            changes['gate_resize'] += 1
    if re.match(r'(?:CLK)?BUFX(?:0P5|1|2)_', kind) and loads[dict(pin.findall(body))['Y']] > 14:
        kind = re.sub(r'X(?:0P5|1|2)_', 'X4_', kind)
        changes['buffer_resize'] += 1
    if kind.startswith('BUFX') and re.search(r'\.Y\((?:io_(?:out|oe)\[|[fp]sck\))', body):
        kind = 'BUFX16_9TLVT'
        changes['io_resize'] += 1
    # Same truth table and pinout, lower Vt on the timer-to-pad cone.
    # The ATIM dead-time countdown feeds the same output matrix. Include its
    # combinational reduction chain while retaining all sequential cells.
    if name.startswith(('\\soc.gtim.', '\\soc.ioMux.', '\\soc.atim.deadTime_')) and kind.endswith('_9TSVT') and not kind.startswith(('DFF', 'CKGT', 'TIE')):
        kind = kind.replace('_9TSVT', '_9TLVT')
        changes['low_vt'] += 1

    def connect(p):
        port, net = p.groups()
        if port in outputs:
            return p[0]
        # Delay only the registered WWDG request before its shared reset gate.
        # This preserves a common release path for both RCC synchronizer FFs.
        if net.strip() == r'\soc.rcc.watchdogReset':
            net = buffer(net, 'DEL2X1_9TSVT')
            changes['watchdog_delay'] += 1
        if net in branches:
            used[net] += 1
            net = branches[net][(used[net] - 1) % len(branches[net])]
        # Same-clock MPC IWDG trip also feeds asynchronous RCC reset flops.
        # Delay the common request before fanout, not each synchronizer leg.
        if net.strip() == r'\soc.iwdg.slow_pulse':
            net = buffer(net, 'DEL2X1_9TSVT')
            changes['iwdg_delay'] += 1
        # Keep the common backup reset pulse intact across both domains.
        if net.strip() == r'\soc.bkp.backupReset':
            net = buffer(net, 'DEL2X1_9TSVT')
            changes['backup_delay'] += 1
        if kind == 'ics55_ecos_rom_1024x32_m8_b1' and port == 'CEB':
            net = buffer(net, 'DEL2X1_9TSVT')
        if kind == 'ics55_ecos_rom_1024x32_m8_b1' and port == 'A':
            # Isolate the macro hold requirement from the shared CPU address nets.
            bits = net.strip('{} ').split(',')
            assert len(bits) == 10
            net = '{' + ', '.join(buffer(bit.strip()+' ', 'DEL2X1_9TSVT') for bit in bits) + '}'
        if ram and port in ('A', 'D', 'WEB', 'CEB', 'GWEB'):
            # Delay each bit independently, including replicated write mask pins.
            bits = net.strip('{} ').split(',')
            delayed = []
            for bit in bits:
                wire = bit.strip() + ' '
                for _ in range(3):
                    wire = buffer(wire, 'DEL4X1_9TSVT')
                delayed.append(wire)
            net = '{' + ', '.join(delayed) + '}' if len(bits) > 1 else delayed[0]
        if name.startswith('\\soc.rcc.') and port in ('RN', 'SN') and ('retained_' in name or '_zz_axi_aw_ready' in name):
            net = buffer(net, 'DEL2X1_9TSVT')
        return f'.{port}({net})'
    return f'  {kind} {name}  (\n{pin.sub(connect, body)}  );'

top = cell.sub(repair, top)
assert changes['SRAM'] == 2 and changes['DEL4X1_9TSVT'] == 155 * 3
assert all(used[n] == loads[n] for n in branches)
assert changes['watchdog_delay'] == 1, 'Review WWDG reset mapping'
if r'\soc.iwdg.' in top:
    assert changes['iwdg_delay'] == 1, 'Review MPC IWDG reset mapping'
if r'\soc.bkp.' in top:
    assert changes['backup_delay'] == 1, 'Review backup reset distribution'
    assert 'oe_drv_3' in top and 'oe_drv_2' in top, 'Review flash enable aliases'
# Declare the ECO wires before first use, including under default_nettype none.
first = cell.search(top).start()
top = top[:first] + '\n'.join(extra) + '\n' + top[first:]
dest.write_text(header + 'module MacroTop(' + top)
print('Split nets', len(branches), dict(changes))

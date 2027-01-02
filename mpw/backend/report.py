"""Summarize complete ECC runs. Draw a floorplan directly from the DEF coordinates."""
import argparse
from collections import Counter
import csv
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
from audit import audit

cli = argparse.ArgumentParser(description=__doc__)
cli.add_argument('project',type=Path)
cli.add_argument('workspace')
cli.add_argument('output',type=Path)
cli.add_argument('--def-only', action='store_true', help='inspect a completed DEF even when ECC snapshot export did not finish')
args = cli.parse_args()
base = args.project.resolve()
ws = base/args.workspace
out = args.output
out.mkdir(exist_ok=True,parents=True)
config = json.loads((ws/'config/floorplan_ecc.json').read_text())
plan = Path(config['io_placer']['io_cell']['file_path']).parent
lef = Path(os.environ['ECC_PDK_ROOT'])/'IP/IO/lef/IC055L_GPIO3P3V_CDG_6M.lef'
flow = json.loads((ws/'home/flow.json').read_text())['steps']
steps = {s['name']:ws/s['directory'] for s in flow if s['state']=='Success'}
post = next(s for s in flow if s['name']=='post_floorplan')
fp = ws/post['directory'] if args.def_only else steps['post_floorplan']
syn = steps['synthesis']
layout = fp/'output/ChipTop_post_floorplan.def.gz'
log_path = fp/'log/post_floorplan.log'
if args.def_only and (fp/'data/fp/fp.log').exists():
    log_path = fp/'data/fp/fp.log'
log = re.sub(r'\x1b\[[0-9;]+m','',log_path.read_text())
assert 'PG access: 12 connected ports, 0 required unresolved ports, 0 optional unresolved ports' in log
assert 'IO core PG: 8 connected ports, 0 unresolved ports' in log
with gzip.open(layout,'rt') as stream:
    result = audit(stream,lef,plan/'bond.csv')
if not result['ok']:
    raise SystemExit(str(result['defects'])[:1400])
side,height = result['size_um']
assert side == height and side in (1300,1400)
name = f'die{int(side)}' + ('-def-only' if args.def_only else '')
ploc = (fp/'output/power.ploc').read_text().splitlines()
sources = Counter(line.split()[-1] for line in ploc if line and not line.startswith('#'))
assert sources==dict.fromkeys(('VDD','VSS','VDDIO','VSSIO'),4),sources
stats = json.loads((syn/'feature/synthesis_stat.json').read_text())['design']
counts = stats['num_cells_by_type']
standard = sum(n for k,n in counts.items() if '_9T' in k)
assert counts['CKGTX1_9TSVT']==18 and counts['PLL_TOP']==1
assert counts['PDBSDU']==46 and counts['PDISDU']==9 and counts['POSCXFR']==1
assert standard + 60 == stats['num_cells']
qor = json.loads((syn/'feature/post_synthesis/qor_summary.json').read_text())
pw = json.loads((syn/'feature/post_synthesis/power_summary.json').read_text())
area = stats['area']-57*3585-24000-118163.84545
places = 0
scale = result['dbu_per_um']
stripes = []
with gzip.open(layout,'rt') as stream:
    for line in stream:
        if line.startswith('ROW '):
            f = line.split()
            assert f[2]=='SC9T_site' and f[6]=='DO' and f[8:11]==['BY','1','STEP']
            places += int(f[7])*int(f[11])/scale*1.8
        if line.startswith('SPECIALNETS '):
            net = ''
        if line.startswith('NETS '):
            break
        if line.strip().startswith(('- VDD ', '- VSS ')):
            net = line.split()[1]
        if ' RDL ' in line and 'STRIPE' in line:
            m = re.search(r'RDL (\d+).*?\( (\d+) (\d+) \) \( (\d+) \* \)',line)
            if m:
                thick,x,y,r = (float(i)/scale for i in m.groups())
                stripes.append((net,x,y,r,thick))
assert len(stripes)==sum(s['horizontal_rdl'] for s in result['specialnets'].values())
summary = {k:result[k] for k in ('size_um','macros','roles','io','sides','ring_contacts','defects')}
usable = places
if not args.def_only:
    layout_stats = json.loads((fp/'feature/post_floorplan.db.json').read_text())['Design Layout']
    assert layout_stats['placed_macros']==4 and layout_stats['unplaced_macros']==0
    assert not any(layout_stats[key] for key in ('macro_halo_conflicts','macro_overlap_pairs','macro_outside_core_area','outside_die_area'))
    assert abs(layout_stats['row_area'] - places)<0.01
    assert abs(layout_stats['std_cell_demand_area'] - area)<0.01
    usable = layout_stats['usable_row_area']
    assert abs(area/usable - layout_stats['std_cell_utilization']) < 1e-6
    summary['ecc_layout'] = layout_stats
    preview = fp/'output/ChipTop_post_floorplan.png'
    if preview.is_file():
        (out/(name+'.png')).write_bytes(preview.read_bytes())
summary.update(ecc_post_floorplan_state=post['state'], def_only=args.def_only,
    sources=sources,rdl_stripes=Counter(s[0] for s in stripes),
    pdn_warnings=[line.split(' Warn ')[-1] for line in log.splitlines() if ' Warn ' in line],
    mesh_pitch_um={s['routing_layer_name']:s['pitch_micron'] for s in config['pdn_generator']['stripe']},
    timing_constraint_sha256=hashlib.sha256((base/'timing.toml').read_bytes()).hexdigest(),
    standard_cell_area_um2=round(area,3), standard_cells=standard,
    row_area_um2=round(places,3), gross_row_utilization_percent=round(100*area/places,3),
    usable_row_utilization_percent=None if args.def_only else round(100*area/usable,3),
    mapping_area_um2=stats['area'], power_uw=round(sum(pw[k] for k in ('internal_uw','leakage_uw','switching_uw')),4),
    timing=qor['summary'],electrical_violations=qor['design_statistics']['tdrc'],
    def_sha256=hashlib.sha256(layout.read_bytes()).hexdigest(),
    netlist_sha256=hashlib.sha256((syn/'output/ChipTop_synthesis_sim.v.gz').read_bytes()).hexdigest())
(out/(name+'.json')).write_text(json.dumps(summary,indent=2,sort_keys=True)+'\n')
(out/(name+'.csv')).write_bytes((plan/'bond.csv').read_bytes())
# Squares and routes use the same physical scale. This is a simplified view.
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="820" height="820" viewBox="0 0 {side:g} {side:g}">',
       '<style>text{font-family:sans-serif;font-size:20px;text-anchor:middle;fill:#fff} .label{fill:#193750;font-size:28px;font-weight:bold}</style>']

def rect(x,y,w,h,c):
    svg.append(f'<rect x="{x:g}" y="{side-y-h:g}" width="{w:g}" height="{h:g}" fill="{c}"/>')

def text(x,y,s,cls=''):
    svg.append(f'<text class="{cls}" x="{x:g}" y="{side-y:g}">{s}</text>')

rect(0,0,side,side,'#b9c8d4')
rect(119.5,119.5,side-239,side-239,'#f4f8fa')
for net,x,y,r,h in stripes:
    rect(x,y-h/2,r-x,h,'#f2dfd6' if net=='VDD' else '#dce8f2')
for info in result['macros'].values():
    x,y,r,t = info['bbox_um']
    cell = info['master']
    desc = 'PLL' if cell=='PLL_TOP' else 'ROM 4 KiB' if 'rom' in cell else 'SRAM 8 KiB' if '2048' in cell else 'SRAM 12 KiB'
    rect(x,y,r-x,t-y,'#6c529b' if cell=='PLL_TOP' else '#246780')
    text((x+r)/2,(y+t)/2-7,desc)
for row in csv.DictReader((plan/'bond.csv').open()):
    s = row['signal']
    if s=='NC': continue
    offset = float(row['start_um_ccw'])
    width = 60 if s=='clkin' else 30
    p = side-offset-width
    far = side-119.5
    x,y,w,h = {'bottom':(offset,0,width,119.5), 'right':(far,offset,119.5,width),
               'top':(p,far,width,119.5),'left':(0,p,119.5,width)}[row['edge']]
    c = '#177f72' if s.startswith('gpio') else '#e7903e' if s.startswith('flash') else '#253b53' if s in sources else '#6351a3'
    svg.append(f'<g><title>{row["lead"]} {s}</title>')
    rect(x,y,w,h,c)
    text(x+w/2,y+h/2-7,row['lead'])
    svg.append('</g>')
svg.append('<g opacity="0.85">')
rect(side/2-255,side/2-76,510,152,'#f4f8fa')
svg.append('</g>')
text(side/2,side/2+21,'ECOS32V003   /   ICS55','label')
text(side/2,side/2-24,f'{int(side)} µm × {int(side)} µm   /   {100*area/usable:.1f}%','label')
(out/(name+'.svg')).write_text('\n'.join(svg+['</svg>'])+'\n')
print('PASS DEF audit',name,'56 signals, 16 PG, four macros, MET4 abutments',result['ring_contacts'], 'row occupancy',summary['usable_row_utilization_percent'])

"""Bind a verified ChipTop floorplan checkpoint to the ECC back-end stages."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import subprocess
import sys

cli=argparse.ArgumentParser(description=__doc__)
cli.add_argument('checkpoint',type=Path,help='ECC workspace containing post_floorplan')
cli.add_argument('project',type=Path,help='new directory')
args=cli.parse_args()
ws=args.checkpoint.resolve()
p=args.project.resolve()
root=Path(__file__).resolve().parents[2]
steps={s['name']:ws/s['directory'] for s in json.loads((ws/'home/flow.json').read_text())['steps'] if s['state']=='Success'}
fp=steps['post_floorplan']
side=int(json.loads((fp/'feature/post_floorplan.db.json').read_text())['Design Layout']['die_bounding_width'])
summary=json.loads((root/f'mpw/reports/die{side}.json').read_text())
layout=fp/'output/ChipTop_post_floorplan.def.gz'
netlist=fp/'output/ChipTop_post_floorplan.v.gz'
if hashlib.sha256(layout.read_bytes()).hexdigest()!=summary['def_sha256'] or summary['defects'] or summary['def_only']:
    sys.exit('Floorplan does not match the reviewed checkpoint')
synthesis=steps['synthesis']/'output/ChipTop_synthesis_sim.v.gz'
if hashlib.sha256(synthesis.read_bytes()).hexdigest()!=summary['netlist_sha256']:
    sys.exit('Synthesis view does not match the reviewed checkpoint')
with gzip.open(netlist,'rt') as stream:
    if not any('module ChipTop' in line for line in stream):
        sys.exit('Wrong physical netlist top')
subprocess.run([sys.executable,'-B',root/'mpw/backend/project.py',p,'--side',str(side)],check=True)
for src in (p/'rtl').iterdir():
    if (ws.parent/'rtl'/src.name).read_bytes()!=src.read_bytes():
        sys.exit(f'Input changed since floorplan: {src.name}')
assert hashlib.sha256((p/'timing.toml').read_bytes()).hexdigest()==summary['timing_constraint_sha256']
corners=[]
corner_files=set()
for key,temp,std,io,mem,pll in [
    ('MAX',125,'ss_v1p08_125c','ss_v1p08_v2p97_125c','ss1p08v125ccmax','max'),
    ('WCL',-40,'ss_v1p08_-40c','ss_v1p08_v2p97_m40c','ss1p08vm40ccmax','max'),
    ('TYP',25,'tt_v1p2_25c','tt_v1p20_v3p30_25c','tt1p2v25cctyp','typ'),
    ('MIN',-40,'ff_v1p32_-40c','ff_v1p32_v3p63_m40c','ff1p32vm40ccmin','min'),
    ('ML',125,'ff_v1p32_125c','ff_v1p32_v3p63_125c','ff1p32v125ccmin','min')]:
    ip=p/'process/IP'
    paths=[ip/f'STD_cell/ICsprout55_SC9T_BASIC_{v}/liberty/ICsprout55_9T{v}_{std}_basic_nldm.lib' for v in ('SVT','LVT','HVT')]
    paths += [ip/f'IO/liberty/ic055l_gpio3p3v_cdg_{io}_nldm.lib',root/f'Peripheral/spinal/target/mpw/pll/lib/PLL_TOP_{pll}.lib']
    paths += [root/'Ecosip'/cell/f'lib/{cell}_{mem}.lib' for cell in ('ics55_ecos_sram_2048x32_m8','ics55_ecos_sram_3072x32_m8','ics55_ecos_rom_1024x32_m8_b1')]
    assert all(f.is_file() for f in paths),paths
    corner_files.update(paths)
    corners.append(f'{{corner="{key}",temperature={temp},path={json.dumps(list(map(str,paths)))}}}')
config=p/'ecc.toml'
text=config.read_text().replace('[design]',f'[design]\ndef="{layout}"\nnetlist="{netlist}"')
text=text.replace('[params.sta]', '[params.sta]\nliberty = ['+',\n'.join(corners)+']\n')
text += f'''\n[params.replay]
enabled=false
[params.geometry]
clock_tree=false
[params.rcx]
thread_num=1
[params.step.placement.place]
target_density=0.55
num_threads=4
[params.emir]
technology_file_path="{p}/process/techfile/ICsprout55_RCworst.tech"
'''
config.write_text(text)
manifest=p/'inputs.sha256'
lines=[row for row in manifest.read_text().splitlines() if not row.endswith('/ecc.toml')]
for src in (config,layout,netlist,synthesis,*sorted(corner_files)):
    lines.append(f'{hashlib.sha256(src.read_bytes()).hexdigest()}  {src}')
manifest.write_text('\n'.join(lines)+'\n')
subprocess.run(['ecc','workspace','create','flow','--project',p,'--from','preplace','--to','harden','--plain'],check=True)
subprocess.run(['ecc','run','--project',p,'--workspace','flow','--resume','--plain'],check=True)

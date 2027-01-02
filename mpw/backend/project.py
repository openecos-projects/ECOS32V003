"""Create an isolated ICS55 ECC project. Stop at abstract post_floorplan."""
import argparse
import hashlib
import json
import os
import re
from pathlib import Path
import shutil
from ring import generate

parser = argparse.ArgumentParser()
parser.add_argument('project', type=Path)
parser.add_argument('--side', type=int, choices=(1300, 1400), default=1400)
parser.add_argument('--rtl-dir', type=Path, help='use the generated CPU and SoC files from a checked snapshot')
args = parser.parse_args()
root = Path(__file__).resolve().parents[2]
build = root/'Peripheral/spinal/target/mpw'
pdk = Path(os.environ['ECC_PDK_ROOT']).resolve()
out = args.project.resolve()
rtl = out/'rtl'
out.mkdir(parents=True, exist_ok=False)
rtl.mkdir()
generated = args.rtl_dir or build/'rtl'
for path in [generated/'cpu.v', generated/'Soc.v', *sorted((root/'mpw/rtl').glob('*.sv'))]:
    shutil.copy(path, rtl/path.name)
# The original handoff and fresh SpinalHDL builds use different ROM instance names.
rom_instances = re.findall(r'^\s*ics55_ecos_rom_1024x32_m8_b1\s+(\w+)\s*\(',
                           (rtl/'Soc.v').read_text(), re.MULTILINE)
if len(rom_instances) != 1:
    raise SystemExit(f'Expected one compiled Boot ROM instance in Soc.v, found {rom_instances}')
rom_instance = rom_instances[0]
shutil.copy(root/'mpw/backend/io.json', out/'io.json')
shutil.copy(root/'mpw/backend/timing.toml', out/'timing.toml')
# Resolve both the v2 PDK directory layout and ECC's flat RC lookup.
process = out/'process'
tech = process/'techfile'
tech.mkdir(parents=True)
for item in ('IP','prtech','pv','VERSION'):
    (process/item).symlink_to(pdk/item)
for pattern in ('*','tech/*.tech','signoff/*.captab'):
    for item in (pdk/'techfile').glob(pattern):
        if not (tech/item.name).exists():
            (tech/item.name).symlink_to(item)
lefs, libs, gds = [], [], []
for vt in ('SVT','LVT','HVT'):
    lib = process/f'IP/STD_cell/ICsprout55_SC9T_BASIC_{vt}'
    lefs.append(lib/f'lef/ICsprout55_9T{vt}_basic.lef')
    libs.append(lib/f'liberty/ICsprout55_9T{vt}_ss_v1p08_125c_basic_nldm.lib')
    gds.append(lib/f'gds/ICsprout55_9T{vt}_basic.gds')
io = process/'IP/IO'
lefs.extend([io/'lef/IC055L_GPIO3P3V_CDG_6M.lef', build/'pll/lef/PLL_TOP.lef'])
libs.extend([io/'liberty/ic055l_gpio3p3v_cdg_ss_v1p08_v2p97_125c_nldm.lib', build/'pll/lib/PLL_TOP_max.lib'])
gds.extend([io/'gds/IC055L_GPIO3P3V_CDG_6M_0901.gds', io/'gds/IC055L_PAD_1P6M_5IM_T4M2.gds'])
for suffix in ('sram_2048x32_m8','sram_3072x32_m8','rom_1024x32_m8_b1'):
    cell = 'ics55_ecos_'+suffix
    lib = root/'Ecosip'/cell
    lefs.append(lib/f'lef/{cell}.lef')
    libs.append(lib/f'lib/{cell}_ss1p08v125ccmax.lib')

def paths(seq):
    return json.dumps([str(path) for path in seq])

# Trial only. The analog and driver supplies are provisionally on the 1.2 V
# grid. An approved isolation and bonding plan is required before tapeout.
rails = {'VDD': ('VDD','VNW','DVDD','DVDD_DRV','AVDD'),
         'VSS': ('VSS','VPW','DVSS','DVSS_DRV','AVSS'),
         'VDDIO': ('VDDD',), 'VSSIO': ('VSSD',), 'POC': ('POC',)}
connect = ',\n'.join(f'  {{net_name="{net}", instance_pin_name="{pin}", is_power={str(net.startswith("VDD")).lower()}}}'
                    for net,pins in rails.items() for pin in pins)
side = args.side
generate(out, side)
(out/'ecc.toml').write_text(f'''[design]
name = "ChipTop"
top = "ChipTop"
rtl = {paths(['rtl/'+p.name for p in sorted(rtl.iterdir())])}
sdc = "timing.toml"
[pdk]
name = "ics55"
root = "{process}"
[pdk.overrides]
lefs = {paths(lefs)}
libs = {paths(libs)}
gds = {paths(gds)}
dont_use = ["BENCX*", "DFFSRQX*", "DFFSRX*", "*AO222*", "*2BB2*", "*AOI222*", "*AOI33*", "*OA222*", "*OAI222*", "*OAI33*", "*NOR4*", "ICG*", "CKGT*"]
[flow]
preset = "rtl2gds"
[params.synthesis]
strategy = "DELAY 4"
[params.sta]
max_parallel_corners = 1
[params.floorplan]
core_margin = [140,140.4]
[params.floorplan.die_builder]
mode = "die_size"
die_size = {{width_micron={side}, height_micron={side}}}
[params.macro]
placements = [
  {{instance="u_pll", x=195.8, y=154.8, orientation="MX"}},
  {{instance="soc.fabric.xbar.rom.{rom_instance}", x=174.0, y=324.0, orientation="R0"}},
  {{instance="soc.fabric.sram0.ram", x=174.0, y=802.8, orientation="R0"}},
  {{instance="soc.fabric.sram1.ram", x=780.0, y=802.8, orientation="R0"}}
]
[params.floorplan.io_placer]
mode = "io_cell"
io_layer_list = ["MET2","MET3","MET4","MET5"]
[params.floorplan.io_placer.io_cell]
mode = "file"
file_path = "{out}/ring.txt"
definition_file_path = "{out}/io.json"
power.target_group_spacing = 1000.0
auto_resize.enable = false
[params.floorplan.pdn_generator]
core_power_net = "VDD"
core_ground_net = "VSS"
global_connect = [
{connect}
]
io_core_connect = {{enable=true, nets=["VDD","VSS"], pin_layers=["MET3","MET4","MET5","T4M2","RDL"], min_contacts_per_port=2, fail_on_unresolved=true}}
stripe = [
  {{routing_layer_name="MET3",width_micron=1.0,pitch_micron=10.8,offset_micron=0.0}},
  {{routing_layer_name="MET4",width_micron=1.0,pitch_micron=20.0,offset_micron=0.5}},
  {{routing_layer_name="MET5",width_micron=1.0,pitch_micron=16.0,offset_micron=0.5}},
  {{routing_layer_name="T4M2",width_micron=6.0,pitch_micron=16.0,offset_micron=0.5}},
  {{routing_layer_name="RDL",width_micron=35.0,pitch_micron=90.0,offset_micron=50.0}}
]
connect_layers = [
  {{bottom_routing_layer_name="MET1",top_routing_layer_name="MET4"}},
  {{bottom_routing_layer_name="MET3",top_routing_layer_name="MET4"}},
  {{bottom_routing_layer_name="MET4",top_routing_layer_name="MET5"}},
  {{bottom_routing_layer_name="MET5",top_routing_layer_name="T4M2"}},
  {{bottom_routing_layer_name="T4M2",top_routing_layer_name="RDL"}}
]
''')
inputs = [*rtl.iterdir(),out/'timing.toml',out/'ecc.toml',out/'io.json',out/'bond.csv',out/'ring.txt',*lefs,*libs,*gds]
(out/'inputs.sha256').write_text(''.join(f'{hashlib.sha256(p.read_bytes()).hexdigest()}  {p}\n' for p in inputs))

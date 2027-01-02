#!/usr/bin/env bash
# Synthesis and pre-layout timing of the user slot, excluding the shared Frame and pads.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ECC_PDK_ROOT:?Set ICS55 v2 PDK root}"
mhz=${1:-100}
case $mhz in 50|100) ;; *) exit 2;; esac
out=${2:-$PWD/Peripheral/spinal/target/mpc/ecc-$mhz}
if [[ -e $out ]]; then echo 'Select an unused workspace' >&2; exit 1; fi
mkdir -p "$out/rtl"
cp mpc/rtl/MacroTop.sv Peripheral/spinal/target/mpc/"$mhz"/rtl/{Soc.v,cpu.v} "$out/rtl/"
if [[ -n ${3:-} ]]; then
  [[ $mhz == 100 ]] || exit 2
  for file in cpu.v Soc.v MacroTop.sv; do cmp "$3/rtl/$file" "$out/rtl/$file"; done
  python3 mpc/repair.py "$3/default/01_synthesis_yosys/output/ecos_mpc_synthesis_sim.v.gz" "$out/buffered.v"
  NETLIST="$out/buffered.v" CORNER=ff sta -no_init -exit mpc/sta.tcl >"$out/short.log" 2>&1
  python3 mpc/hold.py "$out/buffered.v" "$out/short.log" "$out/rtl/eco.v"
fi
python3 - "$out" "$mhz" <<'PY'
import json,sys
from pathlib import Path
out=Path(sys.argv[1]);period=1000/int(sys.argv[2]);lefs=[];libs=[]
for vt in ['SVT','LVT','HVT']:
    cell=Path('IP/STD_cell')/f'ICsprout55_SC9T_BASIC_{vt}'
    lefs.append(str(cell/'lef'/f'ICsprout55_9T{vt}_basic.lef'))
    libs.append(str(cell/'liberty'/f'ICsprout55_9T{vt}_ss_v1p08_125c_basic_nldm.lib'))
for name in ['ics55_ecos_sram_2048x32_m8','ics55_ecos_sram_3072x32_m8','ics55_ecos_rom_1024x32_m8_b1']:
    macro=Path('Ecosip').resolve()/name
    lefs.append(str(macro/'lef'/f'{name}.lef'))
    libs.append(str(macro/'lib'/f'{name}_ss1p08v125ccmax.lib'))
rtl = ['rtl/eco.v'] if (out/'rtl/eco.v').exists() else ['rtl/cpu.v','rtl/Soc.v','rtl/MacroTop.sv']
(out/'ecc.toml').write_text(f'''[design]
name = "ecos_mpc"
top = "MacroTop"
rtl = {json.dumps(rtl)}
sdc = "timing.tcl"
[pdk]
name = "ics55"
root = ""
[pdk.overrides]
lefs = {json.dumps(lefs)}
libs = {json.dumps(libs)}
[flow]
preset = "syn_sta"
[params.synthesis]
strategy = "DELAY 4"
[params.sta]
max_parallel_corners = 1
''')
(out/'timing.tcl').write_text(f'''primary_clocks = "create_clock -name CLK_clock -period {period} [get_ports clock]"
generated_clocks = ""
clock_groups = ""
io_constraints = ""
timing_exceptions = ""
''')
PY
ecc check --project "$out"
ecc run --project "$out" --preset syn_sta
step=$out/default/01_synthesis_yosys
grep 'Found and reported' "$step/report/synthesis_check.rpt"
head -n 12 "$step/report/post_synthesis/qor_summary.rpt"
python3 - "$step/feature" <<'PY'
import json,sys
from pathlib import Path
p=Path(sys.argv[1]); stats=json.loads((p/'synthesis_stat.json').read_text())['design']
for w in (2048,3072): assert stats['num_cells_by_type'][f'ics55_ecos_sram_{w}x32_m8']==1
assert stats['num_cells_by_type']['ics55_ecos_rom_1024x32_m8_b1']==1
print('Mapped area',stats['area'])
q=json.loads((p/'post_synthesis/qor_summary.json').read_text())
if q['design_statistics']['tdrc'] or any(q['summary'][k]['nvp'] or q['summary'][k]['wns']<0 for k in ('setup','hold')):
    sys.exit('ECC reports outstanding violations')
PY

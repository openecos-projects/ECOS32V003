#!/usr/bin/env bash
# Run ECC on the combined DMA, Crossbar, two SRAM controllers/macros and MMIO bridge.
set -euo pipefail
cd "$(dirname "$0")/../../../../.."
: "${ECC_PDK_ROOT:?Set ECC_PDK_ROOT to the ICS55 v2 PDK}"
spinal=Peripheral/spinal
config=$spinal/Peripheral/Dma/ecc
project=${1:-$PWD/$spinal/target/dma/ecc-joint}
if [[ -e $project ]]; then echo "Use a new output directory: $project" >&2; exit 1; fi
(cd "$spinal" && sbt 'runMain CPU_TEST.peripheral.Dma.GenerateDmaSubsystem')
mkdir -p "$project/rtl"
cp verilog/DmaSubsystem.v "$project/rtl/"
cp "$config/timing_constraints_template.tcl" "$project/"
if [[ ${ICS55_BUFFERS:-0} == 1 ]]; then
  # Optional physical-interface experiment. No latency or timing exception changes.
  python3 "$config/buffer-cut.py" "$project/rtl/DmaSubsystem.v" "$spinal/Soc/test/sram-hold.v"
fi
python3 - "$project" <<'PY'
from pathlib import Path
import sys,os,json
project=Path(sys.argv[1])
pdk=Path(os.environ['ECC_PDK_ROOT']).resolve()
lefs=[];libs=[]
for vt in ['SVT','LVT','HVT']:
    cell=Path(f'IP/STD_cell/ICsprout55_SC9T_BASIC_{vt}')
    lefs.append(str(cell/'lef'/f'ICsprout55_9T{vt}_basic.lef'))
    libs.append(str(cell/'liberty'/f'ICsprout55_9T{vt}_ss_v1p08_125c_basic_nldm.lib'))
for depth in [2048,3072]:
    name=f'ics55_ecos_sram_{depth}x32_m8'
    macro=Path('Ecosip').resolve()/name
    lefs.append(str(macro/'lef'/f'{name}.lef'))
    libs.append(str(macro/'lib'/f'{name}_ss1p08v125ccmax.lib'))
for f in lefs+libs:
    if not (pdk/f).is_file():raise FileNotFoundError(f)
(project/'ecc.toml').write_text(f'''[design]
name = "dma_joint"
top = "DmaSubsystem"
rtl = ["rtl/DmaSubsystem.v"]
sdc = "timing_constraints_template.tcl"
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
PY
ecc check --project "$project"
ecc run --project "$project" --preset syn_sta
step=$project/default/01_synthesis_yosys
for m in ics55_ecos_sram_{2048,3072}x32_m8; do
  grep -q "$m" "$step/feature/synthesis_stat.json"
  grep -q "${m}_ss1p08v125ccmax.lib" "$step/log/synthesis.log"
done
test -s "$step/feature/post_synthesis/timing_paths.json"
head -n 12 "$step/report/post_synthesis/qor_summary.rpt"

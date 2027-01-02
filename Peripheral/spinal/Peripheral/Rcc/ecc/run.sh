#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../../.."
: "${ECC_PDK_ROOT:?ICS55 v2 PDK required}"
d=Peripheral/spinal/Peripheral/Rcc
project=${1:-$PWD/Peripheral/spinal/target/rcc/ecc}
if [[ -e $project ]]; then echo 'Choose a fresh ECC workspace' >&2; exit 1; fi
(cd Peripheral/spinal && sbt 'runMain CPU_TEST.peripheral.Rcc.RccGen')
mkdir -p "$project/rtl"
cp verilog/AxiLite4Rcc.v "$project/rtl/"
if [[ ${ICS55_HOLD:-0} == 1 ]]; then
  python3 "$d/ecc/buffer.py" "$project/rtl/AxiLite4Rcc.v"
fi
cp "$d/ecc/ecc.toml" "$d/ecc/timing_constraints_template.tcl" "$project/"
ecc check --project "$project"
ecc run --project "$project" --preset syn_sta
step=$project/default/01_synthesis_yosys
head -n 12 "$step/report/post_synthesis/qor_summary.rpt"
test -s "$step/feature/post_synthesis/timing_paths.json"
grep -q 'Found and reported 0 problems' "$step/report/synthesis_check.rpt"
python3 - "$step/feature" <<'PY'
from pathlib import Path
import json, sys
features = Path(sys.argv[1])
design = json.loads((features/'synthesis_stat.json').read_text())['design']
if design['num_cells_by_type'].get('CKGTX1_9TSVT', 0) < 8:
    raise SystemExit('Missing functional clock gates')
qor = json.loads((features/'post_synthesis/qor_summary.json').read_text())
for key in ('setup','hold'):
    summary = qor['summary'][key]
    if summary['wns'] < 0 or summary['nvp']:
        raise SystemExit(f'{key} violation: {summary}')
if qor['design_statistics']['tdrc']:
    raise SystemExit('Electrical violations: check qor_summary.rpt')
print('PASS ECC SS setup/hold and electrical checks, area', design['area'])
PY
for vt in LVT SVT; do
  lib=$ECC_PDK_ROOT/IP/STD_cell/ICsprout55_SC9T_BASIC_$vt/liberty/ICsprout55_9T${vt}_ss_v1p08_125c_basic_nldm.lib
  yosys -ql "$project/$vt.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir \"$lib\"; write_verilog -noattr \"$project/$vt.v\""
done
gzip -dc "$step/output/ecos_rcc_synthesis_sim.v.gz" > "$project/gate.v"
iverilog -g2012 -DLIBERTY_MODELS -s rcc_tb -o "$project/gate" "$d/test/rcc_tb.sv" "$project/gate.v" "$project/SVT.v" "$project/LVT.v" "$d/test/icg.v" "$d/../Dma/ecc/icg-functional.v"
for half in 10 6.25; do timeout 60 vvp "$project/gate" +half=$half; done

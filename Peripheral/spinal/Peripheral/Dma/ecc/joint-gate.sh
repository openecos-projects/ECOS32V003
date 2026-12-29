#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
project=$(realpath "$1")
cd "$here/../../../../.."
: "${ECC_PDK_ROOT:?Set the ICS55 v2 PDK root}"
out=$project/gate
mkdir -p "$out"
for vt in SVT LVT; do
  lib=$ECC_PDK_ROOT/IP/STD_cell/ICsprout55_SC9T_BASIC_$vt/liberty/ICsprout55_9T${vt}_ss_v1p08_125c_basic_nldm.lib
  yosys -ql "$out/$vt.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir \"$lib\"; write_verilog -noattr \"$out/$vt.v\""
done
python3 - "$project/rtl/DmaSubsystem.v" > "$out/idle-targets.svh" <<'PY'
import sys,re
from pathlib import Path
header=Path(sys.argv[1]).read_text().split(');',1)[0]
ports=re.findall(r'input\s+wire\s*(?:\[(\d+):0\])?\s*((?:peripheral|flash|psram)_\w+)',header)
assert ports
print(',\n'.join(f".{p}({int(width or 0)+1}'b0)" for width,p in ports))
PY
gzip -dc "$project/default/01_synthesis_yosys/output/dma_joint_synthesis_sim.v.gz" > "$out/gate.v"
for rtl in "$project/rtl/DmaSubsystem.v" "$out/gate.v"; do
  iverilog -g2012 -I"$out" -s joint_tb -o "$out/run" "$here/joint_tb.sv" "$rtl" "$out/SVT.v" "$out/LVT.v" "$here/icg-functional.v" Ecosip/ics55_ecos_sram_*x32_m8/verilog/*x32_m8.v
  timeout 90 vvp "$out/run" | tee "$out/$(basename "$rtl").log"
  grep -q '^PASS DMA subsystem:' "$out/$(basename "$rtl").log"
done

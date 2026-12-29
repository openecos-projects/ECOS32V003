#!/usr/bin/env bash
# Usage: gate.sh /absolute/path/to/ecc/project default balance0 ...
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
project=$(realpath "$1")
shift
: "${ECC_PDK_ROOT:?Point ECC_PDK_ROOT at the ICS55 v2 PDK}"
out="$project/gate-checks"
mkdir -p "$out"
for vt in SVT LVT; do
  lib=$ECC_PDK_ROOT/IP/STD_cell/ICsprout55_SC9T_BASIC_$vt/liberty/ICsprout55_9T${vt}_ss_v1p08_125c_basic_nldm.lib
  yosys -ql "$out/$vt.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir \"$lib\"; write_verilog -noattr \"$out/$vt.v\""
done
for workspace in "$@"; do
  echo "Testing $workspace"
  gzip -dc "$project/$workspace/01_synthesis_yosys/output/ecos_dma_synthesis_sim.v.gz" > "$out/$workspace.v"
  iverilog -g2012 -s dma_tb -o "$out/sim" "$here/../test/dma_tb.sv" "$out/$workspace.v" "$out/SVT.v" "$out/LVT.v" "$here/icg-functional.v"
  timeout 120 vvp "$out/sim" | tee "$out/$workspace.log"
  grep -q '^PASS DMA checks=' "$out/$workspace.log"
done

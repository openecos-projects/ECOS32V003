#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p target/xbar
sbt 'set Compile / unmanagedSources += baseDirectory.value / "bench/xbar/Fabric.scala"' 'runMain bench.xbar.Generate'
python3 bench/xbar/sim.py
macro=ics55_ecos_sram_512x32_m4
for top in CompactSystem FactoryFastSystem; do
  yosys -ql "target/xbar/$top.log" -p "read_verilog -lib ../../Ecosip/$macro/verilog/${macro}_stub.v; read_verilog target/xbar/$top.v; hierarchy -check -top $top; proc; flatten; opt; check -assert; select -assert-count 2 t:$macro"
  grep 'Found and reported' "target/xbar/$top.log" | tail -1
done
if [[ -n ${LIBERTY:-} ]]; then bench/xbar/map.sh; fi

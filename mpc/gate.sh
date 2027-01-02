#!/usr/bin/env bash
# Functional netlist simulation only. No SDF or timing checks.
set -euo pipefail
cd "$(dirname "$0")/.."
b=$PWD/Peripheral/spinal/target/mpc
mhz=${1:-50}
case $mhz in 50|100) ;; *) exit 2;; esac
out=${2:-$b/ecc-$mhz}
for file in cpu.v Soc.v MacroTop.sv; do cmp "$out/rtl/$file" "$b/$mhz/rtl/$file"; done
gzip -dc "$out/default/01_synthesis_yosys/output/ecos_mpc_synthesis_sim.v.gz" > "$out/sim.v"
iverilog -g2012 -s MacroTb -o "$out/sim" "$b/$mhz/tests/MacroTb.sv" "$out/sim.v" \
  "$b/$mhz/build/prepared/library-0.sv" "$b/$mhz/models/rom.v" Ecosip/*m8/verilog/*m8.v
timeout 300 vvp "$out/sim" | tee "$out/sim.log"
grep -q 'PASS mpc109-v1' "$out/sim.log"

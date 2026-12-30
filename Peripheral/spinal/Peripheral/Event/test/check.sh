#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=target/event
mkdir -p "$out"
sbt 'runMain CPU_TEST.Soc.SystemRegression event'
for mhz in 50 80 100; do
  rtl=$out/$mhz/AxiLite4Event.v
  half=$(awk -v f="$mhz" 'BEGIN {print 500/f}')
  iverilog -g2012 -s event_tb -o "$out/unit" Peripheral/Event/test/event_tb.sv "$rtl"
  timeout 60 vvp "$out/unit" +half=$half | tee "$out/$half.log"
  grep -q '^PASS Event Matrix' "$out/$half.log"
done
yosys -ql "$out/structure.log" -p "read_verilog -sv $rtl; hierarchy -check -top AxiLite4Event; proc; opt; check -assert; select -assert-none t:\$dlatch"
grep 'Found and reported' "$out/structure.log" | tail -1
if [[ -n ${LIBERTY:-} ]]; then
  yosys -ql "$out/map.log" -p "read_verilog -sv $rtl; synth -top AxiLite4Event -noabc; dfflibmap -liberty \"$LIBERTY\"; abc -liberty \"$LIBERTY\"; clean; stat -liberty \"$LIBERTY\"; write_verilog -noattr $out/mapped.v; design -reset; read_liberty -ignore_miss_func -ignore_miss_dir \"$LIBERTY\"; write_verilog -noattr $out/lib.v"
  grep 'Chip area' "$out/map.log"
  iverilog -g2012 -s event_tb -o "$out/gate" Peripheral/Event/test/event_tb.sv "$out/mapped.v" "$out/lib.v"
  timeout 60 vvp "$out/gate" +half=5 | tee "$out/gate.log"
  grep -q '^PASS Event Matrix' "$out/gate.log"
fi

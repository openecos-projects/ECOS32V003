#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
d=Peripheral/Rcc/test
out=target/rcc
mkdir -p "$out"
sbt 'runMain CPU_TEST.Soc.SystemRegression rcc'
for mhz in 50 80 100; do
  rtl=$out/$mhz/AxiLite4Rcc.v
  iverilog -g2012 -DMHZ=$mhz -s rcc_tb -o "$out/unit" "$d/rcc_tb.sv" "$d/icg.v" "$rtl"
  timeout 60 vvp "$out/unit" +half="$(awk -v f="$mhz" 'BEGIN {print 500/f}')"
done
yosys -ql "$out/structure.log" -p "read_verilog -sv $d/icg.v $rtl; hierarchy -check -top AxiLite4Rcc; proc; opt; check -assert; select -assert-count 8 t:CKGTX1_9TSVT; select -assert-none t:\$dlatch"
grep 'Found and reported' "$out/structure.log" | tail -1

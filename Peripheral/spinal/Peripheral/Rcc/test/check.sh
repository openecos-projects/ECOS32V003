#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
d=Peripheral/Rcc/test
out=target/rcc
rtl=../../verilog/AxiLite4Rcc.v
mkdir -p "$out"
sbt 'runMain CPU_TEST.peripheral.Rcc.RccGen'
iverilog -g2012 -s rcc_tb -o "$out/unit" "$d/rcc_tb.sv" "$d/icg.v" "$rtl"
for half in 10 6.25; do timeout 60 vvp "$out/unit" +half=$half; done
yosys -ql "$out/structure.log" -p "read_verilog -sv $d/icg.v $rtl; hierarchy -check -top AxiLite4Rcc; proc; opt; check -assert; select -assert-count 8 t:CKGTX1_9TSVT; select -assert-none t:\$dlatch"
grep 'Found and reported' "$out/structure.log" | tail -1

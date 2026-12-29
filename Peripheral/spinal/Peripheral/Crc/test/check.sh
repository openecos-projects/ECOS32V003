#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=target/crc
rtl=../../verilog/AxiLite4Crc.v
mkdir -p "$out"
sbt 'runMain CPU_TEST.peripheral.Crc.CrcGen'
python3 Peripheral/Crc/test/vectors.py > "$out/crc.hex"
iverilog -g2012 -s crc_tb -o "$out/unit" Peripheral/Crc/test/crc_tb.sv "$rtl"
for half in 10 6.25 5; do
  (cd "$out" && timeout 60 vvp unit +half=$half) | tee "$out/$half.log"
  grep -q '^PASS CRC' "$out/$half.log"
done
yosys -ql "$out/structure.log" -p "read_verilog -sv $rtl; hierarchy -check -top AxiLite4Crc; proc; opt; check -assert; select -assert-none t:\$dlatch"
grep 'Found and reported' "$out/structure.log" | tail -1
if [[ -n ${LIBERTY:-} ]]; then
  yosys -ql "$out/map.log" -p "read_verilog -sv $rtl; synth -top AxiLite4Crc -noabc; dfflibmap -liberty \"$LIBERTY\"; abc -liberty \"$LIBERTY\"; clean; stat -liberty \"$LIBERTY\"; write_verilog -noattr $out/mapped.v; design -reset; read_liberty -ignore_miss_func -ignore_miss_dir \"$LIBERTY\"; write_verilog -noattr $out/lib.v"
  grep 'Chip area' "$out/map.log"
  iverilog -g2012 -s crc_tb -o "$out/gate" Peripheral/Crc/test/crc_tb.sv "$out/mapped.v" "$out/lib.v"
  (cd "$out" && timeout 60 vvp gate +half=5) | tee "$out/gate.log"
  grep -q '^PASS CRC' "$out/gate.log"
fi

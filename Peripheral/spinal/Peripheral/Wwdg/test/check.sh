#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=target/wwdg
rtl=../../verilog/AxiLite4Wwdg.v
mkdir -p "$out"
sbt 'runMain CPU_TEST.peripheral.Wwdg.WwdgGen'
iverilog -g2012 -s wwdg_tb -o "$out/unit" Peripheral/Wwdg/test/wwdg_tb.sv "$rtl"
for half in 10 6.25 5; do
  timeout 60 vvp "$out/unit" +half=$half | tee "$out/$half.log"
  grep -q '^PASS WWDG' "$out/$half.log"
done
yosys -ql "$out/structure.log" -p "read_verilog -sv $rtl; hierarchy -check -top AxiLite4Wwdg; proc; opt; check -assert; select -assert-none t:\$dlatch"
grep 'Found and reported' "$out/structure.log" | tail -1
if [[ -n ${LIBERTY:-} ]]; then
  yosys -ql "$out/map.log" -p "read_verilog -sv $rtl; synth -top AxiLite4Wwdg -noabc; dfflibmap -liberty \"$LIBERTY\"; abc -liberty \"$LIBERTY\"; clean; stat -liberty \"$LIBERTY\"; write_verilog -noattr $out/mapped.v; design -reset; read_liberty -ignore_miss_func -ignore_miss_dir \"$LIBERTY\"; write_verilog -noattr $out/lib.v"
  grep 'Chip area' "$out/map.log"
  iverilog -g2012 -s wwdg_tb -o "$out/gate" Peripheral/Wwdg/test/wwdg_tb.sv "$out/mapped.v" "$out/lib.v"
  timeout 60 vvp "$out/gate" +half=5 | tee "$out/gate.log"
  grep -q '^PASS WWDG' "$out/gate.log"
fi

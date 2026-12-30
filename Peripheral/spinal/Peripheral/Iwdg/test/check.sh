#!/usr/bin/env bash
set -eo pipefail
cd "$(dirname "$0")/../../../../.."
if [[ -z ${LIBERTY:-} && -f Peripheral/spinal/target/atim-tools/pr-env ]]; then
  source Peripheral/spinal/target/atim-tools/pr-env
fi
cd Peripheral/spinal
set -u
out=Peripheral/Iwdg/test/target
mkdir -p target "$out"
flock target/c8-sbt.lock sbt 'runMain CPU_TEST.peripheral.Iwdg.IwdgGen' | tee "$out/build.log"
grep -Fq '[Done]' "$out/build.log"
for mhz in 50 80 100; do
  half=$(awk -v f=$mhz 'BEGIN {print 500/f}')
  rtl=$out/$mhz/AxiLite4Iwdg.v
  grep -q '^module AxiLite4Iwdg ' "$rtl"
  iverilog -g2012 -s iwdg_tb -o "$out/unit" Peripheral/Iwdg/test/iwdg_tb.sv "$rtl"
  timeout 60 vvp "$out/unit" +half=$half | tee "$out/$half.log"
  grep -q '^PASS IWDG' "$out/$half.log"
done
yosys -ql "$out/structure.log" -p "read_verilog -sv $rtl; hierarchy -check -top AxiLite4Iwdg; proc; opt; check -assert; select -assert-none t:\$dlatch"
grep 'Found and reported' "$out/structure.log" | tail -1
if [[ -n ${LIBERTY:-} && -n ${FAST_LIBERTY:-} ]]; then
  export NETLIST=$out/mapped.v
  yosys -ql "$out/map.log" -p "read_verilog $rtl; synth -top AxiLite4Iwdg -flatten -noabc; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr Peripheral/Atim/test/ics55.constr -D 10000; iopadmap -bits -outpad BUFX0P5_9TSVT A:Y AxiLite4Iwdg/o:*; splitnets -format _; clean -purge; stat -liberty $LIBERTY; write_verilog -noattr -noexpr -nodec $NETLIST; design -reset; read_liberty -ignore_miss_func -ignore_miss_dir $LIBERTY; write_verilog -noattr $out/models.v"
  grep 'Chip area' "$out/map.log"
  iverilog -g2012 -s iwdg_tb -o "$out/gate" Peripheral/Iwdg/test/iwdg_tb.sv "$NETLIST" "$out/models.v"
  timeout 180 vvp "$out/gate" +half=5 | tee "$out/gate.log"
  grep -q '^PASS IWDG' "$out/gate.log"
  for delay in max min; do
    lib=$LIBERTY; if [[ $delay == min ]]; then lib=$FAST_LIBERTY; fi
    log=$out/$delay.log
    DELAY=$delay LIBERTY=$lib sta -no_init -exit Peripheral/Iwdg/test/timing.tcl >"$log" 2>&1
    grep 'slack (' "$log"
    if grep -E '^Error|^Warning|VIOLATED' "$log"; then exit 1; fi
    for domain in sys slow; do grep -q "Path Group: $domain" "$log"; done
  done
fi

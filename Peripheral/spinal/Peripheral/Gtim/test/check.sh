#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
d=Peripheral/Gtim/test
out=$PWD/target/gtim
export TOP=AxiLite4Gtim
sbt 'runMain CPU_TEST.peripheral.Gtim.GtimRegression' 'runMain CPU_TEST.peripheral.Gtim.GtimGen'
for mhz in 50 80 100; do
  iverilog -g2012 -ISoc/test/io -DMHZ=$mhz -s tb -o "$out/test" "$d/Gtim.sv" "$out/$mhz/$TOP.v"
  timeout 30 vvp "$out/test"
done
synth="read_verilog $out/100/$TOP.v; synth -flatten -noabc -top $TOP; check -assert; select -assert-none t:\$_DLATCH*; stat"
if [[ -n ${LIBERTY:-} ]]; then
  synth+="; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr Peripheral/Atim/test/ics55.constr -D 10000; splitnets -format _; clean -purge; stat -liberty $LIBERTY; write_verilog -noexpr -noattr -nodec $out/mapped.v"
fi
yosys -ql "$out/synth.log" -p "$synth"
if [[ -n ${LIBERTY:-} ]]; then
  export NETLIST=$out/mapped.v
  grep 'Chip area' "$out/synth.log"
  yosys -ql "$out/lib.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir $LIBERTY; write_verilog -noattr $out/models.v"
  iverilog -g2012 -ISoc/test/io -DMHZ=100 -s tb -o "$out/gate" "$d/Gtim.sv" "$out/models.v" "$NETLIST"
  timeout 30 vvp "$out/gate"
  for delay in max min; do
    lib=$LIBERTY
    if [[ $delay == min ]]; then lib=${FAST_LIBERTY:?}; fi
    DELAY=$delay LIBERTY=$lib sta -no_init -exit Soc/test/io/timing.tcl >"$out/$delay.log" 2>&1
    grep 'slack (' "$out/$delay.log"
    [[ $(grep -c 'slack (MET)' "$out/$delay.log") == 2 ]]
    if grep -E '^Error|^Warning|VIOLATED' "$out/$delay.log"; then exit 1; fi
  done
fi

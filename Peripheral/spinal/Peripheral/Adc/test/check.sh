#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../../.."
user_path=$PATH
slow=${LIBERTY:-}
fast=${FAST_LIBERTY:-}
if [[ -f Peripheral/spinal/target/atim-tools/pr-env ]]; then
  source Peripheral/spinal/target/atim-tools/pr-env
  export PATH="$user_path:$PATH"
fi
export LIBERTY=${slow:-${LIBERTY:?Set LIBERTY for ICS55 SS}}
export FAST_LIBERTY=${fast:-${FAST_LIBERTY:?Set FAST_LIBERTY for ICS55 FF}}
cd Peripheral/spinal
d=Peripheral/Adc/test
out=$PWD/$d/target
mkdir -p target "$out"
export TMPDIR="$out"
for mhz in 50 80 100; do rm -f "$out/$mhz/AxiLite4Adc.v"; done
flock target/c8-sbt.lock sbt 'runMain CPU_TEST.peripheral.Adc.AdcRegression' | tee "$out/gen.log"
for mhz in 50 80 100; do
  rtl=$out/$mhz/AxiLite4Adc.v
  test -s "$rtl"
  iverilog -g2012 -DMHZ=$mhz -s adc_tb -o "$out/$mhz/sim" "$d/adc_tb.sv" "$rtl"
  vvp "$out/$mhz/sim"
done
export NETLIST=$out/mapped.v
yosys -ql "$out/synth.log" -p "read_verilog $rtl; synth -top AxiLite4Adc -flatten -noabc; check -assert; select -assert-none t:\$_DLATCH*; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr $d/ics55.constr -D 8000; splitnets; clean; iopadmap -bits -outpad BUFX0P5_9TSVT A:Y AxiLite4Adc/o:*; stat -liberty $LIBERTY; write_verilog -noattr -noexpr -nodec $NETLIST"
grep 'Chip area' "$out/synth.log"
for mode in max min; do
  lib=$LIBERTY
  if [[ $mode == min ]]; then lib=$FAST_LIBERTY; fi
  MODE=$mode LIBERTY=$lib sta -no_init -exit "$d/timing.tcl" > "$out/$mode.log" 2>&1
  if grep -E '^Error|^Warning|VIOLATED' "$out/$mode.log"; then exit 1; fi
  grep 'slack (MET)' "$out/$mode.log"
done
yosys -ql "$out/models.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir $LIBERTY; write_verilog -noattr $out/models.v"
iverilog -g2012 -DMHZ=100 -s adc_tb -o "$out/gate" "$d/adc_tb.sv" "$out/models.v" "$NETLIST"
vvp "$out/gate"

#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=$PWD/target/dma
d=Peripheral/Dma/test
mkdir -p "$out"
sbt 'runMain CPU_TEST.Soc.SystemRegression dma'
for mhz in 50 80 100; do
  rtl=$out/$mhz/DmaController.v
  iverilog -g2012 -DMHZ=$mhz -s dma_tb -o "$out/sim" "$d/dma_tb.sv" "$rtl"
  vvp "$out/sim"
done
cmd="read_verilog $rtl; synth -top DmaController -flatten -noabc; check -assert; select -assert-none t:\$_DLATCH*; stat"
if [[ -n ${LIBERTY:-} ]]; then
  export NETLIST=$out/mapped.v
  cmd+="; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr Peripheral/Atim/test/ics55.constr -D 10000; splitnets; clean; iopadmap -bits -outpad BUFX0P5_9TSVT A:Y DmaController/o:*; stat -liberty $LIBERTY; write_verilog -noattr -noexpr -nodec $NETLIST"
fi
yosys -ql "$out/synth.log" -p "$cmd"
grep -E 'Found and reported|Chip area' "$out/synth.log" | tail -4
if [[ -n ${LIBERTY:-} ]]; then
  for mode in max min; do
    lib=$LIBERTY
    if [[ $mode == min ]]; then lib=${FAST_LIBERTY:?Set FAST_LIBERTY for fast corner}; fi
    MODE=$mode LIBERTY=$lib sta -no_init -exit "$d/timing.tcl" > "$out/$mode.log" 2>&1
    grep 'slack (' "$out/$mode.log"
    if grep -E '^Error|^Warning|VIOLATED' "$out/$mode.log"; then exit 1; fi
  done
  yosys -ql "$out/models.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir $LIBERTY; write_verilog -noattr $out/models.v"
  iverilog -g2012 -DMHZ=100 -s dma_tb -o "$out/gate" "$d/dma_tb.sv" "$out/models.v" "$NETLIST"
  vvp "$out/gate"
fi

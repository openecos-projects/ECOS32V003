#!/usr/bin/env bash
# Run from any directory. Optionally supply an absolute ICS55 9T SVT LIBERTY path.
set -euo pipefail
cd "$(dirname "$0")/../../.."
testdir=Peripheral/Atim/test
# Keep RTL source names independent of the checkout path for deterministic mapping.
out=target/atim
mkdir -p "$out"
rtl=$out/100/AxiLite4Atim.v
sbt 'runMain CPU_TEST.peripheral.Atim.AtimRegression'
test -s "$rtl"
if grep -qi gtim "$rtl"; then echo 'Unexpected GTIM dependency' >&2; exit 1; fi
iverilog -g2012 -s deadtime_tb -o "$out/deadtime_tb" "$rtl" "$testdir/deadtime_tb.sv"
yosys -ql "$out/proof.log" -p "read_verilog $rtl $testdir/deadtime_safety.v; prep -top deadtime_safety -flatten; async2sync; opt; sat -verify -seq 1 -set-at 1 resetn 0 -tempinduct -maxsteps 6 -prove safe 1"
grep 'Induction step proven' "$out/proof.log"
vvp "$out/deadtime_tb"
for mhz in 50 80 100; do
  iverilog -g2012 -I"$testdir" -s atim_tb -o "$out/atim_tb" "$out/$mhz/AxiLite4Atim.v" "$testdir/atim_tb.sv"
  vvp "$out/atim_tb" +half="$(awk -v f="$mhz" 'BEGIN {print 500/f}')"
done
synth="read_verilog $rtl; hierarchy -check -top AxiLite4Atim; synth -flatten -noabc -top AxiLite4Atim; check -assert; select -assert-none t:\$_DLATCH*; stat"
if [[ -n ${LIBERTY:-} ]]; then
  synth+="; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr $testdir/ics55.constr -script $testdir/map.abc; splitnets; clean; iopadmap -bits -outpad BUFX0P5_9TSVT A:Y AxiLite4Atim/w:axi_* AxiLite4Atim/w:dma* AxiLite4Atim/w:ch* AxiLite4Atim/w:outputsEnabled; stat -liberty $LIBERTY; write_verilog -noattr -noexpr -nodec $out/mapped.v"
fi
yosys -ql "$out/synth.log" -p "$synth"
grep -E 'Found and reported|Chip area' "$out/synth.log" | tail -4
if [[ -n ${LIBERTY:-} ]]; then
  export NETLIST="$out/mapped.v"
  sta -no_init -exit "$testdir/timing.tcl" > "$out/timing.log" 2>&1
  if grep -E '^Error|VIOLATED' "$out/timing.log"; then exit 1; fi
  grep 'slack (MET)' "$out/timing.log"
  if [[ -n ${FAST_LIBERTY:-} ]]; then
    LIBERTY="$FAST_LIBERTY" ATIM_HOLD=1 sta -no_init -exit "$testdir/timing.tcl" > "$out/hold.log" 2>&1
    if grep -E '^Error|VIOLATED' "$out/hold.log"; then exit 1; fi
    grep 'slack (MET)' "$out/hold.log"
  fi
  # Icarus cannot drive the delayed pins in the vendor timing models. Use Liberty logic only.
  yosys -ql "$out/models.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir $LIBERTY; write_verilog -noattr $out/models.v"
  iverilog -g2012 -s gate_tb -o "$out/gate" "$out/models.v" "$NETLIST" "$testdir/gate_tb.sv"
  iverilog -g2012 -s gate_tb -o "$out/ref" "$rtl" "$testdir/gate_tb.sv"
  vvp "$out/ref" +trace="$out/ref.trace"
  vvp "$out/gate" +trace="$out/gate.trace"
  cmp "$out/ref.trace" "$out/gate.trace"
  if grep -q '[xz]' "$out/gate.trace"; then echo 'Unknown gate output' >&2; exit 1; fi
  echo 'PASS RTL vs mapped ports (2048 cycles)'
fi

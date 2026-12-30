#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../../.."
if [[ -z ${LIBERTY:-} && -f Peripheral/spinal/target/atim-tools/pr-env ]]; then
  source Peripheral/spinal/target/atim-tools/pr-env
fi
: "${LIBERTY:?Set ICS55 SS liberty}" "${FAST_LIBERTY:?Set ICS55 FF liberty}"
cd Peripheral/spinal
d=Peripheral/Bkp/test
out=$d/target
top=AxiLite4Bkp
mkdir -p target "$out"
for f in 50 80 100; do rm -f "$out/$f/$top.v"; done
flock target/c8-sbt.lock sbt 'runMain CPU_TEST.peripheral.Bkp.BkpGen' | tee "$out/generate.log"
[[ $(grep -c '\[Done\]' "$out/generate.log") -ge 3 ]]
simulate() {
  local name=$1 freq=$2
  shift 2
  iverilog -g2012 -ISoc/test/io -DMHZ="$freq" -s tb -o "$out/$name.sim" "$d/Bkp.sv" "$@"
  timeout 60 vvp "$out/$name.sim" | tee "$out/$name.log"
  grep -q '^PASS BKP' "$out/$name.log"
}
for f in 50 80 100; do
  rtl=$out/$f/$top.v
  grep -q "^module $top " "$rtl"
  simulate rtl$f "$f" "$rtl"
done
export NETLIST=$out/mapped.v
yosys -ql "$out/synth.log" -p "read_verilog $rtl; hierarchy -check -top $top; proc; check -assert; select -assert-none t:\$dlatch; synth -flatten -noabc -top $top; check -assert; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr Peripheral/Atim/test/ics55.constr -D 10000; splitnets -format _; clean -purge; stat -liberty $LIBERTY; write_verilog -noexpr -noattr -nodec $NETLIST"
grep 'Chip area' "$out/synth.log"
yosys -ql "$out/lib.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir $LIBERTY; write_verilog -noattr $out/models.v"
simulate gate 100 "$out/models.v" "$NETLIST"
for delay in max min; do
  lib=$LIBERTY
  if [[ $delay == min ]]; then lib=$FAST_LIBERTY; fi
  DELAY=$delay LIBERTY=$lib sta -no_init -exit "$d/timing.tcl" >"$out/$delay.log" 2>&1
  grep 'slack (' "$out/$delay.log"
  # Both reports include sys data paths and synchronized reset recovery/removal.
  [[ $(grep -c '^Path Group: sys$' "$out/$delay.log") == 2 ]]
  [[ $(grep -c 'slack (MET)' "$out/$delay.log") == 4 ]]
  if grep -E '^Error|^Warning|VIOLATED' "$out/$delay.log"; then exit 1; fi
done

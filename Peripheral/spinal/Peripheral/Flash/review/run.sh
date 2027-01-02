#!/usr/bin/env bash
# Observation harness. An exit status of zero means the probes ran, not protocol compliance.
set -euo pipefail
cd "$(dirname "$0")/../../.."
d=$PWD/Peripheral/Flash/review
out=$PWD/target/flash-review
mkdir -p "$out"
cp "$d/Review.scala.in" "$out/Review.scala"
sbt "set Compile / unmanagedSources += file(\"$out/Review.scala\")" 'runMain CPU_TEST.Review'
for rw in false true; do
  for mhz in 50 100; do
    p=$out/$rw-$mhz
    iverilog -g2012 -DHALF=$((500/mhz)) -s tb -o "$p/run" "$d/probe.sv" "$p/AxiFlash.v"
    for mode in {0..15}; do
      timeout 10 vvp "$p/run" +mode=$mode >"$p/$mode.log"
      printf '%s %s MHz ' "$rw" "$mhz"
      grep '^SUMMARY' "$p/$mode.log"
    done
  done
  if [[ -n ${LIBERTY:-} ]]; then
    p=$out/$rw-100
    yosys -ql "$p/synth.log" -p "read_verilog $p/AxiFlash.v; synth -flatten -noabc -top AxiFlash; check -assert; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr Peripheral/Atim/test/ics55.constr -D 10000; clean; stat -liberty $LIBERTY; write_verilog -noattr -noexpr -nodec $p/net.v"
    # Expand a concatenated alias for the OpenSTA 2.0 reader only.
    python3 - "$p" <<'PY'
import sys
from pathlib import Path
p=Path(sys.argv[1]); n='core_driver_qspi_rxPins'
s=(p/'net.v').read_text().replace(f'assign {{ {n}[2], {n}[0] }} = {{ {n}[3], {n}[3] }};',
                                 f'assign {n}[2] = {n}[3];\n  assign {n}[0] = {n}[3];')
(p/'sta.v').write_text(s)
PY
    NETLIST=$p/sta.v sta -no_init -exit "$d/timing.tcl" >"$p/sta.log" 2>&1
    if grep -E '^Error|^Warning|VIOLATED' "$p/sta.log"; then exit 1; fi
    grep 'Chip area' "$p/synth.log"
    grep 'slack (' "$p/sta.log"
  fi
done

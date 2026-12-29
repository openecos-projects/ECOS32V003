#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${LIBERTY:?Set LIBERTY to the absolute ICS55 9T SVT SS 1.08 V 125 C .lib path}"
for TOP in Single4 Single5 FactoryDefault FactoryOne FactoryFast Compact; do
  base=target/xbar/$TOP
  export TOP NETLIST=$PWD/$base.net.v
  yosys -ql "$base.log" -p "read_verilog $base.v; synth -top $TOP -flatten -noabc; check -assert; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr Peripheral/Atim/test/ics55.constr -D 10000; splitnets; clean; stat -liberty $LIBERTY; write_verilog -noexpr -noattr -nodec $NETLIST"
  sta -no_init -exit bench/xbar/timing.tcl > "$base.sta" 2>&1
  if grep -E '^Error|^Warning' "$base.sta"; then exit 1; fi
  echo "$TOP"
  grep -E 'Chip area|DFF.*_9TSVT +[0-9]+$' "$base.log" | tail -5
  grep -E 'slack|Startpoint:|Endpoint:' "$base.sta"
done

#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
b=$PWD/Peripheral/spinal/target/mpc
f=$b/frame/integration
python3 "$f/scripts/pll.py" --install
for top in FramePllTb WatchdogClockTb; do
  sources=(mpc/test/WatchdogClockTb.sv)
  if [[ $top == FramePllTb ]]; then
    sources=("$f/tests/pll/FramePllTb.sv" "${ICS55_PLL_ROOT:-$b/frame/.local/ics55_ecos_pll}/verilog/PLL_TOP.behavioral.v")
  fi
  iverilog -g2012 -s "$top" -o "$b/$top" "${sources[@]}" "$f"/rtl/{FramePllControl,FrameClockGate}.sv
  timeout 10 vvp "$b/$top" | tee "$b/$top.log"
done

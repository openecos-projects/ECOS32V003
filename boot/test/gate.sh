#!/usr/bin/env bash
# After mpc/gate.sh: run the ROM path on the same 100 MHz ECC netlist.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=${1:?Pass the 100 MHz ECC project directory}
b=$PWD/Peripheral/spinal/target/mpc
name=ics55_ecos_rom_1024x32_m8_b1
for file in cpu.v Soc.v MacroTop.sv; do cmp "$work/rtl/$file" "$b/100/rtl/$file"; done
mkdir -p "$work/verilog"
cp "$b/../boot/$name.romcode" "$work/verilog/"
iverilog -g2012 -s ready_tb -o "$work/isp-gate" boot/test/ready_tb.sv "$work/sim.v" \
  "$b/100/build/prepared/library-0.sv" Ecosip/*m8/verilog/*m8.v "Ecosip/$name/verilog/$name.v"
(cd "$work" && timeout 240 vvp isp-gate) | tee "$work/isp-gate.log"
grep -q '^PASS BOOT0' "$work/isp-gate.log"

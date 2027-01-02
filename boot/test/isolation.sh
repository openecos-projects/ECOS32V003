#!/usr/bin/env bash
# Check that ROM availability is irrelevant in Flash mode.
set -euo pipefail
cd "$(dirname "$0")/../.."
b=$PWD/Peripheral/spinal/target/mpc
out=$PWD/Peripheral/spinal/target/boot
name=ics55_ecos_rom_1024x32_m8_b1
for model in core stub; do
  top=MacroTb
  if [[ $model == stub ]]; then top=flash_stall; fi
  iverilog -g2012 -s "$top" boot/test/flash_stall.sv -o "$out/flash-$model" "$b/100/tests/MacroTb.sv" \
    "$b/100"/rtl/{Soc.v,cpu.v,MacroTop.sv} Peripheral/spinal/Peripheral/Rcc/test/icg.v \
    Ecosip/*m8/verilog/*m8.v "Ecosip/$name/verilog/${name}_${model}.v"
  # The core view reads the vendor all-zero file. The stub leaves Q undriven.
  (cd "Ecosip/$name" && timeout 90 vvp "$out/flash-$model") | tee "$out/flash-$model.log"
  grep -q '^PASS mpc109-v1' "$out/flash-$model.log"
done

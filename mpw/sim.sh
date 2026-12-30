#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
top=$1; shift
out=$PWD/Peripheral/spinal/target/mpw
pdk=${ECC_PDK_ROOT:-$HOME/PDK/icsprout55-pdk}
dir=${SIM_DIR:-$out/$top}
mkdir -p "$dir"
iverilog -g2012 -s "$top" -DMPW_SIM_SUPPLIES -o "$dir/run" "$@" mpw/rtl/*.sv \
  "$pdk"/IP/IO/verilog/IC055L_GPIO3P3V_CDG.v "$out/pll/verilog/PLL_TOP.behavioral.v" \
  Peripheral/spinal/Peripheral/Rcc/test/icg.v Peripheral/spinal/target/boot/rom.v \
  Ecosip/ics55_ecos_sram_{2048,3072}x32_m8/verilog/*m8.v "$out/rtl/"{Soc,cpu}.v
(cd "$dir" && timeout "${SIM_TIMEOUT:-1200}" vvp run)

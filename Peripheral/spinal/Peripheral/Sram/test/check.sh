#!/usr/bin/env bash
# Run after Soc/test/check-atim.sh, using the actual three generated SoC files.
set -euo pipefail
cd "$(dirname "$0")/../../../../.."
p=Peripheral/spinal
out=$p/target/sram-check
mkdir -p "$out"
for mhz in 50 80 100; do
  for depth in 2048 3072; do
    top=AxiSram; base=268435456
    if [[ $depth == 3072 ]]; then top=AxiSram_1; base=268443648; fi
    macro=ics55_ecos_sram_${depth}x32_m8
    iverilog -g2012 -s sram_tb -DMHZ=$mhz -DDUT=$top -DBASE=$base -DWORDS=$depth \
      -o "$out/test" "$p/Peripheral/Sram/test/sram_tb.sv" "$p/target/atim-soc/$mhz/Soc.v" \
      "Ecosip/$macro/verilog/$macro.v"
    timeout 60 vvp "$out/test"
  done
done

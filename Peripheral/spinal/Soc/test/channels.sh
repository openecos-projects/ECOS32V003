#!/usr/bin/env bash
# Use MacroTop and the frequency-specific RTL staged by mpc/prepare.sh.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
d=Peripheral/spinal/Soc/test
p=Peripheral/spinal/target
out=$p/atim-soc/channels
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
mkdir -p "$out"
"${prefix}as" -march=rv32i -mabi=ilp32 "$d/channels.S" -o "$out/test.o"
"${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x20000000 "$out/test.o" -o "$out/test.elf"
"${prefix}objcopy" -O binary --gap-fill 0 --pad-to 0x20001000 "$out/test.elf" "$out/test.bin"
test "$(stat -c%s "$out/test.bin")" = 4096
od -An -v -t x1 "$out/test.bin" >"$out/channels.hex"
for mhz in 50 100; do
  iverilog -g2012 -s channels_tb -DMHZ=$mhz -o "$out/run" "$d/channels_tb.sv" \
    Peripheral/spinal/Peripheral/Rcc/test/icg.v "$p/boot/rom.v" Ecosip/*m8/verilog/*m8.v "$p/mpc/$mhz/rtl/"{MacroTop.sv,Soc.v,cpu.v}
  (cd "$out" && timeout 180 vvp run)
done

#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=Peripheral/spinal/target/loader
mkdir -p "$out"
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
"${prefix}as" -march=rv32im -mabi=ilp32 boot/flash/loader.S -o "$out/loader.o"
"${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x10000000 "$out/loader.o" -o "$out/loader.elf"
"${prefix}objcopy" -O binary "$out/loader.elf" "$out/loader.bin"
test "$(stat -c%s "$out/loader.bin")" -le 8192
"${prefix}size" "$out/loader.elf"

#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
for mode in ${MODES:-0 1}; do
  export SIM_DIR=$PWD/Peripheral/spinal/target/mpw/validation/march-$mode
  mkdir -p "$SIM_DIR"
  image=$SIM_DIR/image
  "${prefix}as" -march=rv32i -mabi=ilp32 --defsym MODE="$mode" mpw/validation/memory.S -o "$image.o"
  "${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x20000000 "$image.o" -o "$image.elf"
  "${prefix}objcopy" -O binary --gap-fill 0 --pad-to 0x20001000 "$image.elf" "$image.bin"
  test "$(stat -c%s "$image.bin")" = 4096
  od -An -v -t x1 "$image.bin" >"$image.hex"
  mpw/sim.sh board_tb mpw/test/board_tb.sv -DMODE="$mode" -DCPU_MARCH | tee "$SIM_DIR/log"
  grep -q '^PASS ChipTop PLL=' "$SIM_DIR/log"
done

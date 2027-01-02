#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
for mode in ${MODES:-0 1}; do
  suite=mpw
  if [[ ${MPW_LOGIC_BOOT:-0} == 1 ]]; then suite=logic-boot; fi
  export SIM_DIR=$PWD/Peripheral/spinal/target/$suite/board-$mode
  mkdir -p "$SIM_DIR"
  image=$SIM_DIR/image
  "${prefix}as" -march=rv32i -mabi=ilp32 --defsym MODE="$mode" mpw/test/board.S -o "$image.o"
  "${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x20000000 "$image.o" -o "$image.elf"
  "${prefix}objcopy" -O binary --gap-fill 0 --pad-to 0x20001000 "$image.elf" "$image.bin"
  test "$(stat -c%s "$image.bin")" = 4096
  od -An -v -t x1 "$image.bin" >"$image.hex"
  mpw/sim.sh board_tb mpw/test/board_tb.sv -DMODE="$mode" | tee "$SIM_DIR/log"
  grep -q '^PASS MPW PLL=' "$SIM_DIR/log"
  pattern=$("${prefix}nm" "$image.elf" | awk '$3=="pattern" {print $1}')
  [[ $pattern =~ ^20000[0-9a-f]{3}$ ]]
  address=$(printf '%x' "$((16#$pattern + 64 - 0x20000000))")
  (cd "$SIM_DIR" && timeout 300 vvp run +bad_addr="$address") | tee "$SIM_DIR/recovery.log"
  grep -q '^PASS SRAM probe' "$SIM_DIR/recovery.log"
done

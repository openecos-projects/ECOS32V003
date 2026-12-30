#!/usr/bin/env bash
# Use the generated views of Soc and SocWithLsi from check-atim.sh.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
d=Peripheral/spinal/Soc/test
p=Peripheral/spinal/target
out=$p/atim-soc
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
for mode in ${MODES:-100lsi 50 80 100}; do
  dir=$out/backup-$mode; mhz=${mode%lsi}
  mkdir -p "$dir"
  top=Soc; asm=();sim=()
  if [[ $mode == 100lsi ]]; then top=SocWithLsi;asm=(--defsym EXTERNAL=1);sim=(-DEXTERNAL);fi
  "${prefix}as" -march=rv32i -mabi=ilp32 "${asm[@]}" "$d/backup.S" -o "$dir/test.o"
  "${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x20000000 "$dir/test.o" -o "$dir/test.elf"
  "${prefix}objcopy" -O binary --gap-fill 0 --pad-to 0x20001000 "$dir/test.elf" "$dir/test.bin"
  test "$(stat -c%s "$dir/test.bin")" = 4096
  od -An -v -t x1 "$dir/test.bin" >"$dir/backup.hex"
  iverilog -g2012 -s backup_tb -DMHZ=$mhz "${sim[@]}" -o "$dir/run" "$d/backup_tb.sv" \
    Peripheral/spinal/Peripheral/Rcc/test/icg.v "$p/boot/rom.v" Ecosip/*m8/verilog/*m8.v "$out/$mhz/$top.v" "$out/cpu.v"
  echo "$top $mhz MHz"
  (cd "$dir" && timeout 300 vvp run)
done

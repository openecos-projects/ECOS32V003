#!/usr/bin/env bash
# Requires check-atim.sh for Soc/SocWithLsi and mpc/prepare.sh for MacroTop.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
d=Peripheral/spinal/Soc/test
p=Peripheral/spinal/target
out=$p/atim-soc
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
for mode in ${MODES:-100lsi 50 80 100 50mpc 100mpc}; do
  dir=$out/backup-$mode; mhz=${mode%lsi};mhz=${mhz%mpc};mhz=${mhz%gate}
  mkdir -p "$dir"
  top=Soc; asm=();sim=()
  if [[ $mode == 100lsi ]]; then top=SocWithLsi;asm=(--defsym EXTERNAL=1);sim=(-DEXTERNAL);fi
  rtl=("$out/$mhz/$top.v" "$out/cpu.v")
  models=(Peripheral/spinal/Peripheral/Rcc/test/icg.v "$p/boot/rom.v")
  if [[ $mode == *mpc ]]; then
    top=MacroTop;sim=(-DMPC_PINS)
    rtl=("$p/mpc/$mhz/rtl/"{MacroTop.sv,Soc.v,cpu.v})
  elif [[ $mode == 100gate ]]; then
    : "${NETLIST_DIR:?Run mpc/gate.sh 100 and specify the same ECC project directory}"
    for file in cpu.v Soc.v MacroTop.sv; do cmp "$NETLIST_DIR/rtl/$file" "$p/mpc/$mhz/rtl/$file"; done
    gzip -dc "$NETLIST_DIR/default/01_synthesis_yosys/output/ecos_mpc_synthesis_sim.v.gz" > "$dir/netlist.v"
    top=MacroTop;sim=(-DMPC_PINS -DMAPPED)
    rtl=("$dir/netlist.v")
    models=("$p/mpc/$mhz/build/prepared/library-0.sv" "$p/mpc/$mhz/models/rom.v")
  fi
  "${prefix}as" -march=rv32i -mabi=ilp32 "${asm[@]}" "$d/backup.S" -o "$dir/test.o"
  "${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x20000000 "$dir/test.o" -o "$dir/test.elf"
  "${prefix}objcopy" -O binary --gap-fill 0 --pad-to 0x20001000 "$dir/test.elf" "$dir/test.bin"
  test "$(stat -c%s "$dir/test.bin")" = 4096
  od -An -v -t x1 "$dir/test.bin" >"$dir/backup.hex"
  iverilog -g2012 -s backup_tb -DMHZ=$mhz "${sim[@]}" -o "$dir/run" "$d/backup_tb.sv" \
    "${models[@]}" Ecosip/*m8/verilog/*m8.v "${rtl[@]}"
  echo "$top $mhz MHz"
  (cd "$dir" && timeout 600 vvp run)
done

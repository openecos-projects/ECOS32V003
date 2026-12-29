#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
b=$PWD/Peripheral/spinal/target/mpc
mkdir -p "$b"
checkout() {
  local repo=$1 rev=$2 path=$3
  if [[ ! -d $path/.git ]]; then
    git init -q "$path"
    git -C "$path" fetch -q --depth=1 "https://github.com/openecos-projects/$repo.git" "$rev"
    git -C "$path" checkout -q --detach FETCH_HEAD
  fi
  test "$(git -C "$path" rev-parse HEAD)" = "$rev"
}
checkout mpc-frame 777b7fc8d75cf9a5c38f88aa521fb1591943bb04 "$b/frame"
checkout mpc-user-kit ab732c97a500801f79a5d60b8a6dfc41765342f1 "$b/kit"
Ecosip/fetch-sram.sh
boot/build.sh
(cd Peripheral/spinal && sbt 'runMain CPU_TEST.Soc.GenerateMpc')
sv2v --top=darch_cpu_flat core/{darch_decode_pkg,axi_if,darch_adder,darch_div,darch_lzc,darch_mul,darch_qtab,darch_alu,darch_arbiter,darch_csr,darch_exu,darch_gpr,darch_idu,darch_ifu,darch_lsu,darch_cpu}.sv Peripheral/spinal/BlackBox/rtl/darch_cpu_flat.sv > "$b/100/rtl/cpu.v"
Peripheral/spinal/BlackBox/rtl/irq-flat.sh >> "$b/100/rtl/cpu.v"
cp "$b/100/rtl/cpu.v" "$b/50/rtl/"
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
"${prefix}as" -march=rv32i -mabi=ilp32 mpc/test/boot.S -o "$b/boot.o"
"${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x20000000 "$b/boot.o" -o "$b/boot.elf"
"${prefix}objcopy" -O binary "$b/boot.elf" "$b/boot.bin"
python3 mpc/prepare.py

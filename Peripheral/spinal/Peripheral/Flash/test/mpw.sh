#!/usr/bin/env bash
# Standalone 100 MHz Flash RTL only. Uses the same local environment as MPW builds.
set -eo pipefail
cd "$(dirname "$0")/../../../../.."
source Peripheral/spinal/target/atim-tools/pr-env
set -u
cd Peripheral/spinal
out=target/mpw/flash
d=Peripheral/Flash/test
mkdir -p "$out"
flock target/c8-sbt.lock sbt "runMain CPU_TEST.peripheral.Flash.FlashGen $out"
compile_tb() {
  local top=$1 binary=$2 rtl=$3
  shift 3
  iverilog -g2012 -I"$d" -s "$top" -DMHZ=100 -DFLASH_STANDALONE "$@" -o "$out/$binary" \
    "$d/$top.sv" Peripheral/Rcc/test/icg.v "$rtl"
}
run_nor() {
  local rtl=$1 deadline
  shift
  deadline=$(awk '$2=="<=" && $3 ~ /h5f5e100;$/ {print $1}' "$rtl")
  [[ $deadline =~ ^[a-zA-Z0-9_]+$ ]] || { echo 'Check ISP deadline register name' >&2; exit 1; }
  compile_tb nor_tb nor "$rtl" -DDEADLINE="$deadline" "$@"
  timeout 30 vvp "$out/nor"
}
iverilog -g2012 -tnull -s AxiFlash "$out/readonly/AxiFlash.v"
compile_tb xip_tb legacy_tb "$out/default/AxiFlash.v"
timeout 30 vvp "$out/legacy_tb"
run_nor "$out/default/AxiFlash.v"
for ps in 10500 13000; do
  run_nor "$out/safe/AxiFlash.v" -DRT_PS=$ps
  compile_tb xip_tb "xip$ps" "$out/safe/AxiFlash.v" -DRT_PS=$ps
  for mode in +single +quad; do
    timeout 30 vvp "$out/xip$ps" "$mode"
    timeout 30 vvp "$out/xip$ps" "$mode" +data_only
  done
done

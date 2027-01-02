#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$PWD/Peripheral/spinal/target/mpw/validation/divider
mkdir -p "$out"
sv2v --top=darch_div core/{darch_lzc,darch_qtab,darch_div}.sv >"$out/div.v"
iverilog -g2012 -s divider_tb -o "$out/run" mpw/test/divider.sv "$out/div.v"
timeout 90 vvp "$out/run"
case ${1:-} in
  '') ;;
  --compare-reset)
    # Optional in a checkout containing the pre-fix RV32IMA reference.
    git show 76d2234:core/darch_div.sv >"$out/before.sv"
    sv2v --top=darch_div core/{darch_lzc,darch_qtab}.sv "$out/before.sv" >"$out/before.v"
    cp "$out/div.v" "$out/after.v"
    sby -f -d "$out/proof" mpw/test/divider_reset.sby ;;
  *) echo 'Usage: mpw/test/divider.sh [--compare-reset]' >&2; exit 2 ;;
esac

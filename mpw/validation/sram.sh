#!/usr/bin/env bash
set -eo pipefail
cd "$(dirname "$0")/../.."
source Peripheral/spinal/target/atim-tools/pr-env
set -u
base=$PWD/Peripheral/spinal/target/mpw/validation/sram
mkdir -p "$base"
export TMPDIR
TMPDIR=$(mktemp -d "$base/run.XXXXXXXX")
trap 'rm -rf -- "$TMPDIR"' EXIT

simulate() {
    local n=$1 m=ics55_ecos_sram_${1}x32_m8 exe=$TMPDIR/$1 log=$TMPDIR/$1.log
    local f phase a t expected got
    iverilog -g2012 -s sram_tb -DMACRO="$m" -DDEPTH="$n" -o "$exe" \
        "Ecosip/$m/verilog/$m.v" mpw/validation/sram_tb.sv
    vvp "$exe" +fault=0 | tee "$log"
    grep -Fxq "PASS depth=$n cycles=$((145*n)) reads=$((72*n)) masks=$((64*n))" "$log"
    for f in 1 2 3 4; do
        case $f in
            1) phase=march a=$((n-1)) t=$((3*n-1)) expected=00000000 got=ffffffff ;;
            2) phase=mask a=1 t=$((16*n+254)) expected=889245d0 got=089245d0 ;;
            3) phase=march a=0 t=$((3*n+1)) expected=ffffffff got=fffffffe ;;
            4) phase=mask a=0 t=$((16*n+2)) expected=96a53c68 got=96a53c6a ;;
        esac
        if vvp "$exe" +fault="$f" >"$log" 2>&1 || ! grep -Fq \
            "MISMATCH fault=$f phase=$phase addr=$a cycle=$t expected=$expected got=$got web=ffffffff" "$log"; then
            tail -20 "$log" >&2
            echo "Unexpected negative control result depth=$n fault=$f" >&2
            exit 1
        fi
        echo "Detected depth=$n fault=$f phase=$phase addr=$a cycle=$t"
    done
}
python3 -B mpw/validation/sram_views.py
simulate 2048 & first=$!
simulate 3072 & second=$!
status=0
wait "$first" || status=1
wait "$second" || status=1
exit "$status"

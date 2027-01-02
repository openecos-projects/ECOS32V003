#!/usr/bin/env bash
set -eo pipefail
cd "$(dirname "$0")/../.."
source mpw/env.sh
export TMPDIR="$PWD/Peripheral/spinal/target/mpw/clock"
mkdir -p "$TMPDIR"
pll=Peripheral/spinal/target/mpw/pll/verilog/PLL_TOP.behavioral.v
run_clock_test() {
    local out="$TMPDIR/$1.vvp"
    shift
    iverilog -g2012 -s clock_tb -o "$out" "$@" mpw/rtl/ClockSystem.sv mpw/test/clock_tb.sv
    vvp "$out"
}
run_clock_test clock
run_clock_test clock_official -DCLOCK_OFFICIAL "$pll"
iverilog -g2012 -s clock_phase_tb -o "$TMPDIR/phase.vvp" mpw/rtl/ClockSystem.sv mpw/test/clock_phase_tb.sv
vvp "$TMPDIR/phase.vvp"
yosys -q -p 'read_verilog -sv mpw/rtl/ClockSystem.sv; synth -top ClockSystem -noabc; check -assert'

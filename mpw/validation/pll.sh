#!/usr/bin/env bash
set -eo pipefail
cd "$(dirname "$0")/../.."
source Peripheral/spinal/target/atim-tools/pr-env
set -u
export TMPDIR="$PWD/Peripheral/spinal/target/mpw/validation/pll"
mkdir -p "$TMPDIR"
pll="$PWD/Peripheral/spinal/target/mpw/pll"
manifest="$PWD/mpw/pll.sha256"
(cd "$pll" && sha256sum -c "$manifest")
python3 mpw/validation/pll_views.py "$pll"
iverilog -g2012 -tnull -s PLL_TOP "$pll/verilog/PLL_TOP.blackbox.v"
iverilog -g2012 -s pll_tb -o "$TMPDIR/pll.vvp" "$pll/verilog/PLL_TOP.behavioral.v" mpw/validation/pll_tb.sv
timeout 20s vvp "$TMPDIR/pll.vvp" | tee "$TMPDIR/pll.log"
awk '
    /^\[ERROR\]/ {
        if ($0 == "[ERROR] Invalid PLL configuration. PLL output disabled.") invalid++
        else if ($0 == "[ERROR] Invalid PLL reconfiguration.") live++
        else unexpected++
    }
    /^PASS PLL_TOP regression$/ { passed++ }
    END {
        if (invalid != 6 || live != 1 || unexpected || passed != 1) {
            print "Unexpected PLL diagnostics or missing PASS" > "/dev/stderr"
            exit 1
        }
    }
' "$TMPDIR/pll.log"

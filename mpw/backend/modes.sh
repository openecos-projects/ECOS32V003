#!/usr/bin/env bash
# Keep all four individual logs, including failures. Ideal clocks and a sample load.
set -euo pipefail
cd "$(dirname "$0")/../.."
project=$(realpath "${1:?ECC project}")
ws=${2:-default}
dir=$project/$ws/sta-modes
mkdir -p "$dir"
export NETLIST=$dir/mapped.v
gzip -dc "$project/$ws/01_synthesis_yosys/output/ChipTop_synthesis_sim.v.gz" >"$NETLIST"
rc=0
for mode in 0 1; do
  for corner in ss ff; do
    log=$dir/$mode-$corner.log
    CORNER=$corner PLL_MODE=$mode sta -no_init -exit mpw/backend/modes.tcl >"$log" 2>&1
    grep -E '^MODE|^Warning|^Error|^CHECK|^OUTPUTS|^REGISTERS|^BRAKE|^FLASH|slack \(|No paths' "$log"
    if grep -Eq '^Error|^Warning|VIOLATED|No paths' "$log" || ! grep -q 'slack (' "$log"; then rc=1; fi
  done
done
exit "$rc"

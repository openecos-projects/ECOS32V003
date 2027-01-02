#!/usr/bin/env bash
# Keep all four individual logs. Pass a physical .v.gz as argument 3 for propagated clocks.
set -euo pipefail
cd "$(dirname "$0")/../.."
project=$(realpath "${1:?ECC project}")
ws=${2:-default}
dir=$project/$ws/sta-modes
netlist=$project/$ws/01_synthesis_yosys/output/ChipTop_synthesis_sim.v.gz
if [[ -n ${3:-} ]]; then
  netlist=$3
  export MPW_PROPAGATED=1
  dir=$dir/$(basename "$netlist" .v.gz)
fi
mkdir -p "$dir"
export NETLIST=$dir/mapped.v
gzip -dc "$netlist" >"$NETLIST"
rc=0
for mode in 0 1; do
  for corner in ss ff; do
    log=$dir/$mode-$corner.log
    if ! CORNER=$corner PLL_MODE=$mode sta -no_init -exit mpw/backend/modes.tcl >"$log" 2>&1; then rc=1; fi
    grep -E '^MODE|^Warning|^Error|^CHECK|^OUTPUTS|^REGISTERS|^BRAKE|^FLASH|^worst slack|^tns |slack \(|No paths' "$log" || true
    if grep -Eq '^Error|^Warning|VIOLATED|No paths|^worst slack (min|max) -' "$log" || ! grep -q 'slack (' "$log"; then rc=1; fi
  done
done
exit "$rc"

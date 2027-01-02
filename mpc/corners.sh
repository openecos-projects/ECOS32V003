#!/usr/bin/env bash
# Independent OpenSTA checks on ECC's final simulation view (ideal clock tree).
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ECC_PDK_ROOT:?Set ICS55 v2 PDK root}"
out=${1:?Pass the 100 MHz ECC workspace}
export NETLIST=$out/corners.v
python3 - "$out" <<'PY'
import gzip, sys
from pathlib import Path
p = Path(sys.argv[1])
with gzip.open(p/'default/01_synthesis_yosys/output/ecos_mpc_synthesis_sim.v.gz','rt') as src:
    text = src.read()
# Only expand the two bus alias assignments for the OpenSTA 2.0 reader.
text = text.replace('assign { io_oe[7:6], io_oe[3] } = { io_oe[2], io_oe[2], io_oe[2] };',
                    'assign io_oe[7] = io_oe[2]; assign io_oe[6] = io_oe[2]; assign io_oe[3] = io_oe[2];')
text = text.replace('assign { io_out[6], io_out[2] } = { psck, fsck };',
                    'assign io_out[6] = psck; assign io_out[2] = fsck;')
(p/'corners.v').write_text(text)
PY
status=0
for corner in ss ff; do
  log=$out/$corner.log
  CORNER=$corner sta -no_init -exit mpc/sta.tcl >"$log" 2>&1
  grep -E 'Error:|Startpoint:|Endpoint:|slack \(' "$log"
  if grep -Eq 'Error:|VIOLATED' "$log"; then status=1; fi
done
exit "$status"

#!/usr/bin/env bash
# Continue the same synthesis with a fresh floorplan and a fixed bonding order.
set -euo pipefail
cd "$(dirname "$0")/../.."
project=$(realpath "${1:?ECC project}")
size=${2:?1300 or 1400}
ws=${3:-die$size}
case $size in 1300|1400) ;; *) exit 2;; esac
plan=$project/plan-$ws
[[ ! -e $project/$ws && ! -e $plan ]]
for src in mpw/rtl/*.sv Peripheral/spinal/target/mpw/rtl/{Soc,cpu}.v; do cmp "$src" "$project/rtl/${src##*/}"; done
python3 mpw/backend/ring.py "$plan" "$size"
cp mpw/backend/io.json "$plan/"
# Reuse only the mapped netlist, not the previous die's IO or mesh geometry.
mesh=$(python3 - "$project" <<'PY'
import json, sys, tomllib
from pathlib import Path
stripes = tomllib.loads((Path(sys.argv[1])/'ecc.toml').read_text())['params']['floorplan']['pdn_generator']['stripe']
for s in stripes:
    s['pitch_micron'] = {'MET3':10.8,'MET4':20.0,'MET5':16.0,'T4M2':16.0,'RDL':90.0}[s['routing_layer_name']]
print(json.dumps(stripes))
PY
)
ecc workspace fork --project "$project" default "$ws" --from pre_floorplan --plain
ecc param apply --project "$project" --workspace "$ws" --plain \
  --set floorplan.die_builder.die_size.width_micron="$size" \
  --set floorplan.die_builder.die_size.height_micron="$size" \
  --set floorplan.io_placer.io_cell.definition_file_path="$plan/io.json" \
  --set "floorplan.pdn_generator.stripe=$mesh" \
  --set floorplan.io_placer.io_cell.mode=file \
  --set floorplan.io_placer.io_cell.file_path="$plan/ring.txt"
ecc run --project "$project" --workspace "$ws" --from pre_floorplan --to post_floorplan --plain

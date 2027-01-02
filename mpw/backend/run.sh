#!/usr/bin/env bash
# Full chip synthesis followed by two independent constrained die sizes.
set -euo pipefail
cd "$(dirname "$0")/../.."
project=$(realpath -m "${1:?choose a new project directory}")
: "${ECC_PDK_ROOT:?point to the ICS55 v2 PDK}"
python3 -B mpw/backend/project.py "$project" --side 1400
ecc check --project "$project"
ecc run --project "$project" --from synthesis --to post_floorplan --plain
python3 -B mpw/backend/report.py "$project" default "$project/results"
mpw/backend/trial.sh "$project" 1300
python3 -B mpw/backend/report.py "$project" die1300 "$project/results"

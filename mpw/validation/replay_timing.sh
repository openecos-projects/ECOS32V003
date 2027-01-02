#!/usr/bin/env bash
# Replay the 1.4 mm timing trial from the sized PWM layout and Sizer scripts.
set -euo pipefail
cd "$(dirname "$0")/../.."
ws=$(realpath "${1:?pass the PWM timing_optimization workspace}")
source_project=$(realpath "${2:?pass the GPIO sizing project}")
out=$(realpath -m "${3:?pass a new output directory}")
recipes=$PWD/mpw/reports/validation/timing-driven/pwm
mkdir "$out"
python3 -B mpw/validation/replay_eco.py "$ws" "$source_project" "$out/path" --pwm --variant board
pair=$out/path/final/eco
for name in bypass refpair refpairend; do
  python3 -B mpw/validation/io_eco.py "$ws" "$source_project" "$pair.def" "$pair.v" \
    "$recipes/$name.json" "$out/$name"
  pair=$out/$name/legalized/eco
done
python3 -B mpw/validation/threshold.py "$source_project" "$pair.def" "$pair.v" \
  "$recipes/threshold_h.json" "$out/threshold_h"
sha256sum -c --quiet "$out/threshold_h/source.sha256"
pair=$out/threshold_h/seeded
for name in lightclock margin6; do
  python3 -B mpw/validation/io_eco.py "$ws" "$source_project" "$pair.def" "$pair.v" \
    "$recipes/$name.json" "$out/$name"
  pair=$out/$name/legalized/eco
done
python3 -B mpw/validation/threshold.py "$source_project" "$pair.def" "$pair.v" \
  "$recipes/final_svt.json" "$out/final_svt"
sha256sum -c --quiet "$out/final_svt/source.sha256"
python3 -B mpw/validation/brake.py "$ws" "$out/final_svt" "$out/bkin" --buffer buffer24
pair=$out/bkin/legalized/eco
python3 -B mpw/validation/threshold.py "$source_project" "$pair.def" "$pair.v" \
  "$recipes/brake24.json" "$out/brake24"
sha256sum -c --quiet "$out/brake24/source.sha256"
ecc check --project "$out/brake24"

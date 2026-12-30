#!/usr/bin/env bash
# Memory-bounded diagnostic. Keep the verified preplace checkpoint and all later
# timing checks. Only the placement objective loses online timing propagation.
set -euo pipefail
project=$(realpath "${1:?project from continue.py}")
ws=${2:-cpu}
ecc workspace fork --project "$project" flow "$ws" --from placement --plain
ecc param apply --project "$project" --workspace "$ws" --plain \
  --set placement:place.timing_opt_enabled=0 \
  --set placement:place.diff_timing_driven_placement=0 \
  --set placement:place.differentiable_timing_obj=0 \
  --set placement:place.with_sta=0 \
  --set placement:place.timing_eval_flag=0 \
  --set placement:place.enable_net_weighting=0 \
  --set placement:place.pin2pin_net_weighting=0
ecc run --project "$project" --workspace "$ws" --resume --plain

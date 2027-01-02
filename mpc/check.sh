#!/usr/bin/env bash
# Run after prepare.sh with the User Kit toolchain on PATH.
set -euo pipefail
cd "$(dirname "$0")/.."
b=$PWD/Peripheral/spinal/target/mpc
export PYTHONPATH="$b/kit/src${PYTHONPATH:+:$PYTHONPATH}"
python3 -m mpc_macro.macro --root "$b/kit" doctor
mpc/frame.sh
for mhz in 50 100; do
  log=$b/$mhz/export.log
  python3 -m mpc_macro.macro --root "$b/$mhz" --timeout 600 export | tee "$log"
  archive=$(grep '^RTL archive: ' "$log")
  PYTHONPATH="$b/frame/integration/scripts:$PYTHONPATH" python3 mpc/import_test.py "${archive#RTL archive: }"
done

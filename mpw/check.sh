#!/usr/bin/env bash
# Run after preparing the pinned inputs and generating the standalone SoC.
set -euo pipefail
cd "$(dirname "$0")/.."
mpw/test/clock.sh
mpw/sim.sh pads_tb mpw/test/pads_tb.sv
bash Peripheral/spinal/Peripheral/Flash/test/mpw.sh
mpw/test/board.sh
mpw/test/isp.sh

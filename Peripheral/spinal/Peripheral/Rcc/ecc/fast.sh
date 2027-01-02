#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
: "${ECC_PDK_ROOT:?Set the ICS55 v2 PDK root}"
project=$(realpath "$1")
export NETLIST=$project/fast.v
gzip -dc "$project/default/01_synthesis_yosys/output/ecos_rcc_synthesis.v.gz" > "$NETLIST"
sta -no_init -exit "$here/fast.tcl" > "$project/fast.log" 2>&1
grep -E 'Startpoint:|Endpoint:|slack \(' "$project/fast.log"
if grep -Eq '^Error|^Warning|VIOLATED' "$project/fast.log"; then exit 1; fi

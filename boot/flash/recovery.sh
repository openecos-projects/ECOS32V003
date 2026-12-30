#!/usr/bin/env bash
# Reuse the 50 MHz model and real ROM download from boot/flash/check.sh.
set -euo pipefail
cd "$(dirname "$0")/../../Peripheral/spinal/target/loader"
out=$PWD
run_case() {
  local name=$1 expected=$2
  shift 2
  (cd "$out/515" && timeout 500 "$out/v50/Vloader_tb" +size=515 +rate=5 "$@") >"$out/$name.log" 2>&1
  grep -F "$expected" "$out/$name.log"
}
(cd "$out/4" && timeout 500 "$out/v50/Vloader_tb" +size=4 +rate=5) >"$out/minimum.log" 2>&1
grep 'PASS four-byte commit only' "$out/minimum.log"
run_case tooLarge 'PASS reject header, oversize=1' +density=22 +tooLarge
run_case recover 'PASS 50 MHz / 5 Mbaud' +density=22 +interrupt
grep 'PASS reset during WIP' "$out/recover.log"
run_case eightMiB 'PASS 50 MHz / 5 Mbaud' +density=23
for fault in badid blocked malformed; do run_case "$fault" 'PASS reject device' +"$fault"; done
run_case badheader 'PASS reject header' +badheader
for fault in corrupt commitFault; do run_case "$fault" 'PASS reject readback' +"$fault"; done

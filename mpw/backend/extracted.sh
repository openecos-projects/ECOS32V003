#!/usr/bin/env bash
# Independent propagated-clock diagnostics for each static strap, paired with its SPEF.
set -euo pipefail
cd "$(dirname "$0")/../.."
ws=$(realpath "${1:?ECC workspace}")
export MPW_LOAD_PF=${MPW_LOAD_PF:-7}
STA_JOBS=${STA_JOBS:-4}
[[ $STA_JOBS =~ ^[1-9][0-9]*$ ]] || { echo 'STA_JOBS must be a positive integer' >&2; exit 2; }
[[ $MPW_LOAD_PF =~ ^[0-9]+([.][0-9]+)?$ ]] || { echo 'Expected a load in pF' >&2; exit 2; }
unset MPW_GPIO_TRIAL MPW_ELECTRICAL MPW_PATH_PREFIX
kind=extracted
case ${2:-} in
  --electrical) export MPW_ELECTRICAL=1; kind=electrical ;;
  '') ;;
  *) echo 'Usage: extracted.sh WORKSPACE [--electrical]' >&2; exit 2 ;;
esac
out=$ws/sta-modes/$kind-$MPW_LOAD_PF
mkdir -p "$out"
exec 9>"$out/run.lock"
flock 9
export MPW_PROPAGATED=1 NETLIST=$out/mapped.v
python3 - "$ws" <<'PY'
import json,sys,pathlib
ws=pathlib.Path(sys.argv[1])
steps={s['name']:s['state'] for s in json.loads((ws/'home/flow.json').read_text())['steps']}
if steps.get('rcx')!='Success': sys.exit('RCX did not complete')
PY
gzip -dc "$ws"/*_rcx_ecc/output/ChipTop_rcx.v.gz >"$NETLIST"
run_mode() {
  local mode=$1 corner=$2 rc=$3 log=$out/$1-$2-$3.log
  local spefs=("$ws"/*_rcx_ecc/output/ChipTop_"$rc".spef.gz)
  [[ ${#spefs[@]} == 1 && -s ${spefs[0]} ]] || return 1
  MPW_PATH_PREFIX=${log%.log} MPW_SPEF=${spefs[0]} PLL_MODE=$mode CORNER=$corner \
    sta -no_init -exit mpw/backend/modes.tcl >"$log" 2>&1 || return 1
  if [[ $kind == electrical ]]; then
    grep -q '^Clock selected' "$log" && grep -q 'hold skew' "$log" || return 1
    ! grep -Eq '^Error|VIOLATED' "$log"
    return
  fi
  grep -HE '^Error|^Found |^Warning:|^MODE|^worst slack|^tns ' "$log" || true
  [[ $(grep -c '^worst slack ' "$log") == 2 ]] || return 1
  ! grep -Eq '^Error|^Warning|VIOLATED|No paths|^worst slack (min|max) -|^Found [1-9]' "$log"
}
rc=0
specs=(ss:Cworst_125C ss:RCworst_125C ff:Cbest_m40C ff:RCbest_m40C
       wcl:Cworst_m40C wcl:RCworst_m40C tt:TYPICAL_25C ff:Cworst_m40C ff:RCworst_m40C
       ml:Cbest_125C ml:RCbest_125C ml:Cworst_125C ml:RCworst_125C)
for mode in 0 1; do
  pids=()
  for spec in "${specs[@]}"; do
    run_mode "$mode" "${spec%:*}" "${spec#*:}" &
    pids+=("$!")
    if (( ${#pids[@]} >= STA_JOBS )); then
      wait "${pids[0]}" || rc=1
      pids=("${pids[@]:1}")
    fi
  done
  for pid in "${pids[@]}"; do wait "$pid" || rc=1; done
done
exit "$rc"

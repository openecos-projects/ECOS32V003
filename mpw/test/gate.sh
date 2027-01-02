#!/usr/bin/env bash
# Run after board.sh. Zero delay only, with the same chip-level pin peer.
set -euo pipefail
cd "$(dirname "$0")/../.."
project=$(realpath "${1:?pass ECC project directory}")
workspace=${2:-default}
b=$PWD/Peripheral/spinal/target/mpw
pdk=${ECC_PDK_ROOT:-$HOME/PDK/icsprout55-pdk}
for src in mpw/rtl/*.sv "${MPW_SOC_RTL:-$b/rtl/Soc.v}" "$b/rtl/cpu.v"; do cmp "$src" "$project/rtl/${src##*/}"; done
stage=${STAGE:-synthesis}
g=$project/$workspace/chip-sim
extra=()
case $stage in
  synthesis) netlist=$project/$workspace/01_synthesis_yosys/output/ChipTop_synthesis_sim.v.gz ;;
  preplace|placement|cts|legalization|routing|filler)
    g=$g-$stage
    netlist=$(python3 - "$project/$workspace" "$stage" <<'PY'
import json,sys
from pathlib import Path
ws=Path(sys.argv[1]);stage=sys.argv[2]
step=next(s for s in json.loads((ws/'home/flow.json').read_text())['steps'] if s['name']==stage)
if step['state']!='Success':raise SystemExit('Checkpoint not complete: '+stage)
print(ws/step['directory']/'output'/f'ChipTop_{stage}.v.gz')
PY
)
    extra=(-DFLAT_IO mpw/validation/physical.sv) ;;
  *) exit 2 ;;
esac
mkdir -p "$g"
gzip -dc "$netlist" > "$g/mapped.v"
# Icarus does not drive the delayed arguments of specify timing checks.
# Wire them to the undelayed ports without touching the functional UDPs.
python3 - "$pdk" >"$g/functional.v" <<'PY'
import re,sys
from pathlib import Path
for vt in ('SVT','LVT','HVT'):
    p=Path(sys.argv[1])/f'IP/STD_cell/ICsprout55_SC9T_BASIC_{vt}/verilog/ICsprout55_9T{vt}_basic.v'
    text=re.sub(r'\bspecify\b.*?\bendspecify\b','',p.read_text(),flags=re.S)
    print(re.sub(r'\bwire (delayed_[A-Z0-9]+(?:, delayed_[A-Z0-9]+)*);',
                 lambda m:m[0]+'\n'+'\n'.join(f'assign {q} = {q[8:]};' for q in m[1].split(', ')),text))
PY
for mode in ${MODES:-0 1}; do
  cp "$b/board-$mode/image.hex" "$g/image.hex"
  iverilog -g2012 -DGATE -DMODE="$mode" -s board_tb -o "$g/run" "${extra[@]}" mpw/test/board_tb.sv \
    "$g/mapped.v" "$g/functional.v" "$pdk/IP/IO/verilog/IC055L_GPIO3P3V_CDG.v" \
    "$b/pll/verilog/PLL_TOP.behavioral.v" Peripheral/spinal/target/boot/rom.v \
    Ecosip/ics55_ecos_sram_{2048,3072}x32_m8/verilog/*m8.v
  (cd "$g" && timeout 900 vvp run) | awk '{print; if (/^Error_Message:/) exit 1}' | tee "$g/mode-$mode.log"
  grep -q '^PASS mapped ChipTop' "$g/mode-$mode.log"
done

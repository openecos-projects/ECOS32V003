#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
b=$PWD/Peripheral/spinal/target/mpc
frame=$b/frame/integration
export PYTHONPATH="$b/kit/src${PYTHONPATH:+:$PYTHONPATH}"
python3 "$frame/scripts/pll.py" --install
python3 "$frame/scripts/management.py" --output "$b/mgmt.sv"
python3 "$frame/scripts/bootrom.py" --render "$b/mrom"
for mhz in 50 100; do
  design=("$b/$mhz"/rtl/{Soc.v,cpu.v,MacroTop.sv} Peripheral/spinal/Peripheral/Rcc/test/icg.v)
  sim=$b/frame$mhz
  if [[ -n ${1:-} ]]; then
    [[ $mhz == 100 ]] || continue
    design=("$1/sim.v" "$b/$mhz/build/prepared/library-0.sv")
    sim=$1/frame-gate
  fi
  iverilog -g2012 -s MacroTb -I mpc/test -DFRAME_TEST -DMHZ=$mhz -o "$sim" \
    "$frame"/rtl/{FrameTop,FrameClockGate,FrameConfigControl,FrameDesignControl,FrameManager,FramePllControl,FramePllDecode,FramePllPreset,FramePllSim,FrameUart,DesignIoMux}.sv \
    "${ICS55_PLL_ROOT:-$b/frame/.local/ics55_ecos_pll}/verilog/PLL_TOP.behavioral.v" \
    "$b/mgmt.sv" "$b/mrom/FrameRomModel.sv" "${design[@]}" \
    Ecosip/*m8/verilog/*m8.v "$b/$mhz/models/rom.v" "$b/$mhz/tests/MacroTb.sv"
  timeout 300 vvp "$sim" | tee "$sim.log"
  grep -q "PASS FrameTop slot 1, $mhz MHz" "$sim.log"
done

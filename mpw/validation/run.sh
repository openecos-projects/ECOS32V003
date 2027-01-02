#!/usr/bin/env bash
# Rebuild the digital test targets. Individual logs persist even on failure.
set -eo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
mkdir -p Peripheral/spinal/target/mpw/validation
out=$(mktemp -d "$root/Peripheral/spinal/target/mpw/validation/run-XXXXXX")
printf 'Logs: %s\n' "$out"
run_test() {
  local key=$1 rc=0
  shift
  "$@" >"$out/$key.log" 2>&1 || rc=$?
  printf '%s\t%d\n' "$key" "$rc" | tee -a "$out/status.tsv"
  if ((rc)); then tail -25 "$out/$key.log" >&2; return "$rc"; fi
}
(
  source mpw/env.sh
  unset MPW_SOC_RTL MPW_LOGIC_BOOT MODES PLL_MODE
  run_test prepare mpw/prepare.sh
  run_test divider mpw/test/divider.sh
  run_test pll mpw/validation/pll.sh
  run_test sram mpw/validation/sram.sh
  run_test clock mpw/test/clock.sh
  run_test pads mpw/sim.sh pads_tb mpw/test/pads_tb.sv
  run_test boot mpw/validation/boot.sh
  run_test boot-pll env PLL_MODE=1 mpw/test/isp.sh --logic
  run_test memory env MPW_LOGIC_BOOT=1 mpw/validation/memory.sh
  run_test flash bash Peripheral/spinal/Peripheral/Flash/test/mpw.sh
  run_test board mpw/test/board.sh
  run_test isp mpw/test/isp.sh
  run_test isp-pll env PLL_MODE=1 mpw/test/isp.sh
  for ip in Atim Gtim Crc Dma Event Rcc Wwdg Exti SysControl Iwdg Rtc Bkp Pwr Adc Touch Usb; do
    run_test "$ip" bash "Peripheral/spinal/Peripheral/$ip/test/check.sh"
  done
  run_test mmio-proof Peripheral/spinal/Soc/test/check-mmio.sh
  run_test soc Peripheral/spinal/Soc/test/check-atim.sh
  run_test timing-rtl mpw/prepare.sh --timing
  (
    export MPW_SOC_RTL=$root/Peripheral/spinal/target/mpw-pwm/rtl/Soc.v
    run_test timing-board mpw/test/board.sh
    run_test timing-isp mpw/test/isp.sh
    run_test timing-isp-pll env PLL_MODE=1 mpw/test/isp.sh
    run_test timing-memory mpw/validation/memory.sh
    cd Peripheral/spinal
    run_test timing-gtim-compile iverilog -g2012 -ISoc/test/io -DMHZ=100 -s tb \
      -o target/mpw-pwm/timer/test Peripheral/Gtim/test/Gtim.sv target/mpw-pwm/timer/AxiLite4Gtim.v
    run_test timing-gtim vvp target/mpw-pwm/timer/test
    run_test timing-gtim-equiv yosys -s ../../mpw/test/gtim-equivalence.ys
  )
  run_test banks Peripheral/spinal/Peripheral/Sram/test/check.sh
  run_test watchdog Peripheral/spinal/Soc/test/watchdog.sh
  run_test frontends Peripheral/spinal/Soc/test/frontends.sh
  run_test io Peripheral/spinal/Soc/test/io/check.sh
  run_test expansion Peripheral/spinal/Soc/test/expansion/check.sh
  run_test mapping Peripheral/spinal/Soc/test/expansion/map.sh
  run_test fabric Peripheral/spinal/Soc/test/map-fabric.sh
)
# Compatibility fixtures from before the MPW top still cover the loader and bus faults.
(
  source mpw/env.sh
  if [[ -f Peripheral/spinal/target/mpc/env ]]; then source Peripheral/spinal/target/mpc/env; fi
  run_test legacy-prepare mpc/prepare.sh
  run_test legacy-check mpc/check.sh
  run_test backup Peripheral/spinal/Soc/test/backup.sh
  run_test channels Peripheral/spinal/Soc/test/channels.sh
  run_test nor Peripheral/spinal/Peripheral/Flash/test/check.sh
  run_test rom boot/test/check.sh
  run_test isolation boot/test/isolation.sh
  run_test loader boot/flash/check.sh
)

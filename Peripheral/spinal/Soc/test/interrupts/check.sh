#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../../.."
out=Peripheral/spinal/target/interrupt-review
mkdir -p "$out"
status=0
for mhz in 50 80 100; do
  sv2v --top=interrupt_probe -DMHZ=$mhz core/{axi_if,darch_plic,darch_clint}.sv \
    Peripheral/spinal/Soc/test/interrupts/probe.sv > "$out/$mhz.v"
  printf '`timescale 1ns/1ps\n' > "$out/time.v"
  iverilog -g2012 -s interrupt_probe -o "$out/$mhz" "$out/time.v" "$out/$mhz.v"
  timeout 10 vvp "$out/$mhz" | tee "$out/$mhz.log" || status=1
  # Some sv2v/Icarus combinations lower $fatal to $finish with exit code 0.
  grep -qx "FINDINGS $mhz MHz: 0" "$out/$mhz.log" || status=1
done
exit "$status"

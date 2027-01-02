#!/usr/bin/env bash
# Fixed 4 KiB address range implemented with logic, no compiled ROM in this build.
set -euo pipefail
cd "$(dirname "$0")/../.."
mpw/prepare.sh --logic
out=$PWD/Peripheral/spinal/target/logic-boot
rtl=$out/rtl/Soc.v
mkdir -p "$out/boot/verilog"
cp "$out/boot/ics55_ecos_rom_1024x32_m8_b1.romcode" "$out/boot/verilog/"
test -s "$rtl"
if grep -q 'ics55_ecos_rom' "$rtl"; then echo 'Unexpected compiled ROM' >&2; exit 1; fi
iverilog -g2012 -s rom_tb -DLOGIC_BOOT -o "$out/boot/rom" boot/test/rom_tb.sv "$rtl"
(cd "$out/boot" && vvp rom)
yosys -ql "$out/boot/logic.log" -p "read_verilog $rtl; synth -top BootRom; check -assert; select -assert-none t:\$mem*; stat; write_verilog -noattr $out/boot/logic.v"
iverilog -g2012 -s rom_tb -DLOGIC_BOOT -o "$out/boot/mapped" boot/test/rom_tb.sv "$out/boot/logic.v"
(cd "$out/boot" && vvp mapped)
MPW_LOGIC_BOOT=1 mpw/test/board.sh
mpw/test/isp.sh --logic

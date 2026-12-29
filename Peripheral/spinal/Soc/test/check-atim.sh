#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
d=Peripheral/spinal/Soc/test
out=Peripheral/spinal/target/atim-soc
macro=ics55_ecos_sram_512x32_m4
sram=Ecosip/$macro/verilog/$macro
mkdir -p "$out"
(cd Peripheral/spinal && sbt 'runMain CPU_TEST.Soc.GenerateSoc')
sv2v --top=darch_cpu_flat core/{darch_decode_pkg,axi_if,darch_adder,darch_div,darch_lzc,darch_mul,darch_qtab,darch_alu,darch_arbiter,darch_csr,darch_exu,darch_gpr,darch_icache,darch_idu,darch_ifu,darch_lsu,darch_cpu}.sv Peripheral/spinal/BlackBox/rtl/darch_cpu_flat.sv > "$out/cpu.v"
yosys -ql "$out/structure.log" -p "read_verilog -lib ${sram}_stub.v; read_verilog -sv $out/cpu.v verilog/Soc.v; hierarchy -check -top Soc; proc; check -assert; select -assert-count 1 t:AxiLite4Atim; select -assert-count 1 t:AxiLite4Gtim; select -assert-count 1 t:darch_cpu_flat; select -assert-count 1 t:ics55_ecos_sram_512x32_m4"
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
"${prefix}as" -march=rv32i_zicsr -mabi=ilp32 "$d/atim.S" -o "$out/firmware.o"
"${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x20000000 "$out/firmware.o" -o "$out/firmware.elf"
"${prefix}objcopy" -O binary --gap-fill 0 --pad-to 0x20001000 "$out/firmware.elf" "$out/firmware.bin"
test "$(stat -c%s "$out/firmware.bin")" = 4096
od -An -v -t x4 --endian=little "$out/firmware.bin" > "$out/firmware.hex"
iverilog -g2012 -s atim_soc_tb -o "$out/run" "$d/atim_soc_tb.sv" "$sram.v" verilog/Soc.v "$out/cpu.v"
for half in 10 6.25; do (cd "$out" && timeout 60 vvp run +half=$half); done

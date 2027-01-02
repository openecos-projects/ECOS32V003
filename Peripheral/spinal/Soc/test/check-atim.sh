#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
d=Peripheral/spinal/Soc/test
out=Peripheral/spinal/target/atim-soc
rcc=Peripheral/spinal/Peripheral/Rcc/test
bank0=ics55_ecos_sram_2048x32_m8
bank1=ics55_ecos_sram_3072x32_m8
sram0=Ecosip/$bank0/verilog/$bank0
sram1=Ecosip/$bank1/verilog/$bank1
mkdir -p "$out"
boot/build.sh
rom=ics55_ecos_rom_1024x32_m8_b1
(cd Peripheral/spinal && sbt 'runMain CPU_TEST.Soc.GenerateSocRegression' 'runMain CPU_TEST.Soc.GenerateFabricTest')
sv2v --top=darch_cpu_flat core/{darch_decode_pkg,axi_if,darch_adder,darch_div,darch_lzc,darch_mul,darch_qtab,darch_alu,darch_arbiter,darch_csr,darch_exu,darch_gpr,darch_idu,darch_ifu,darch_lsu,darch_cpu}.sv Peripheral/spinal/BlackBox/rtl/darch_cpu_flat.sv > "$out/cpu.v"
Peripheral/spinal/BlackBox/rtl/irq-flat.sh >> "$out/cpu.v"
for top in Soc SocWithMaster; do
  dmaCount=1
  if [[ $top == SocWithMaster ]]; then dmaCount=0; fi
  yosys -ql "$out/$top.log" -p "read_verilog -lib Ecosip/$rom/verilog/${rom}_stub.v ${sram0}_stub.v ${sram1}_stub.v; read_verilog -sv $rcc/icg.v $out/cpu.v $out/100/$top.v; hierarchy -check -top $top; proc; check -assert; select -assert-count $dmaCount t:DmaController; select -assert-count 1 t:AxiLite4Rcc; select -assert-count 1 t:AxiLite4Wwdg; select -assert-count 1 t:AxiLite4Crc; select -assert-count 1 t:AxiLite4Event; select -assert-count 17 t:CKGTX1_9TSVT; select -assert-count 1 t:SystemFabric; select -assert-none t:AxiPsram; select -assert-count 1 t:AxiLite4Atim; select -assert-count 3 t:AxiLite4Gtim*; select -assert-count 3 t:AxiLite4Uart*; select -assert-count 2 t:AxiLite4Spi*; select -assert-count 2 t:AxiLite4I2c*; select -assert-count 1 t:AxiLite4Exti; select -assert-count 1 t:AxiLite4Iwdg; select -assert-count 1 t:AxiLite4SysTick; select -assert-count 1 t:AxiLite4SysInfo; select -assert-count 1 t:AxiLite4Pwr; select -assert-count 1 t:AxiLite4Bkp; select -assert-count 1 t:AxiLite4Rtc; select -assert-count 3 t:AxiLite*Gpio*; select -assert-count 1 t:darch_cpu_flat; select -assert-count 1 t:*darch_irq_flat*; select -assert-none *darch_irq_flat*/t:\$dlatch; select -assert-count 1 t:darch_ifu; select -assert-count 1 t:darch_arbiter; select -assert-none t:darch_icache; select -assert-count 1 t:$rom; select -assert-count 1 t:$bank0; select -assert-count 1 t:$bank1"
done
python3 Peripheral/spinal/bench/xbar/sim.py --production
for mhz in 50 80 100; do
  # Force specialization even at the default frequency. A plain read of the
  # wrapper can hide unresolved AXI references in parameterized instances.
  yosys -ql "$out/irq-$mhz.log" -p "read_verilog -sv $out/cpu.v; hierarchy -check -top darch_irq_flat -chparam SYS_CLOCK_MHZ $mhz; proc; check -assert; select -assert-none t:\$dlatch"
  iverilog -g2012 -DMHZ=$mhz -s irq_bus_tb -o "$out/irq.run" "$d/irq_bus_tb.sv" "$out/cpu.v"
  timeout 10 vvp "$out/irq.run"
done
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
for variant in Soc SocWithMaster SocWriteStall; do
  top=$variant
  asmFlags=()
  simFlags=()
  frequencies=(50 80 100)
  if [[ $variant == SocWriteStall ]]; then
    top=Soc
    frequencies=(100)
    simFlags=(+stallB)
    asmFlags=(--defsym STALL_B=1)
  fi
  if [[ $top == Soc ]]; then asmFlags+=(--defsym DMA_TEST=1); fi
  "${prefix}as" -march=rv32ia_zicsr -mabi=ilp32 -I "$rcc" -I "$d" -I "$d/io" -I Peripheral/spinal/Peripheral/SysControl/test -I Peripheral/spinal/Peripheral/Event/test -I Peripheral/spinal/Peripheral/Crc/test -I Peripheral/spinal/Peripheral/Wwdg/test -I Peripheral/spinal/Peripheral/Dma/test "${asmFlags[@]}" "$d/atim.S" -o "$out/firmware.o"
  "${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x20000000 "$out/firmware.o" -o "$out/firmware.elf"
  "${prefix}objcopy" -O binary --gap-fill 0 --pad-to 0x20004000 "$out/firmware.elf" "$out/firmware.bin"
  test "$(stat -c%s "$out/firmware.bin")" = 16384
  od -An -v -t x4 --endian=little "$out/firmware.bin" > "$out/firmware.hex"
  od -An -v -t x1 "$out/firmware.bin" > "$out/flash.hex"
  flags=()
  if [[ $top == SocWithMaster ]]; then flags=(-DSECOND_MASTER); fi
  for mhz in "${frequencies[@]}"; do
    half=$(awk -v mhz="$mhz" 'BEGIN {print 500/mhz}')
    echo "Running $variant at $mhz MHz (half period $half ns)"
    iverilog -g2012 -I"$d" -I"$rcc" -IPeripheral/spinal/Peripheral/Dma/test "${flags[@]}" -s atim_soc_tb -o "$out/$mhz/$top.run" "$d/atim_soc_tb.sv" "$rcc/icg.v" Peripheral/spinal/target/boot/rom.v "$sram0.v" "$sram1.v" "$out/$mhz/$top.v" "$out/cpu.v"
    (cd "$out" && timeout 300 vvp "$mhz/$top.run" +half=$half "${simFlags[@]}")
  done
done

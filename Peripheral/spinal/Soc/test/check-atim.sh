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
(cd Peripheral/spinal && flock target/c8-sbt.lock sbt 'runMain CPU_TEST.Soc.GenerateSocRegression' 'runMain CPU_TEST.Soc.GenerateFabricTest')
sv2v --top=darch_cpu_flat core/{darch_decode_pkg,axi_if,darch_adder,darch_div,darch_lzc,darch_mul,darch_qtab,darch_alu,darch_arbiter,darch_csr,darch_exu,darch_gpr,darch_idu,darch_ifu,darch_lsu,darch_cpu}.sv Peripheral/spinal/BlackBox/rtl/darch_cpu_flat.sv > "$out/cpu.v"
Peripheral/spinal/BlackBox/rtl/irq-flat.sh >> "$out/cpu.v"
check_structure() {
  local dir=$1 top=$2 dmaCount
  dmaCount=1
  if [[ $top == SocWithMaster ]]; then dmaCount=0; fi
  yosys -ql "$dir/$top.log" -p "read_verilog -lib Ecosip/$rom/verilog/${rom}_stub.v ${sram0}_stub.v ${sram1}_stub.v; read_verilog -sv $rcc/icg.v $out/cpu.v $dir/100/$top.v; hierarchy -check -top $top; proc; check -assert; select -assert-count $dmaCount t:DmaController; select -assert-count 1 t:AxiLite4Rcc; select -assert-count 1 t:AxiLite4Wwdg; select -assert-count 1 t:AxiLite4Crc; select -assert-count 1 t:AxiLite4Event; select -assert-count 17 t:CKGTX1_9TSVT; select -assert-count 1 t:SystemFabric; select -assert-none t:AxiPsram; select -assert-count 1 t:AxiLite4Atim; select -assert-count 3 t:AxiLite4Gtim*; select -assert-count 3 t:AxiLite4Uart*; select -assert-count 2 t:AxiLite4Spi*; select -assert-count 2 t:AxiLite4I2c*; select -assert-count 1 t:AxiLite4Exti; select -assert-count 1 t:AxiLite4Iwdg; select -assert-count 1 t:AxiLite4SysTick; select -assert-count 1 t:AxiLite4SysInfo; select -assert-count 1 t:AxiLite4Pwr; select -assert-count 1 t:AxiLite4Bkp; select -assert-count 1 t:AxiLite4Rtc; select -assert-count 3 t:AxiLite*Gpio*; select -assert-count 1 t:darch_cpu_flat; select -assert-count 1 t:*darch_irq_flat*; select -assert-none *darch_irq_flat*/t:\$dlatch; select -assert-count 1 t:darch_ifu; select -assert-count 1 t:darch_arbiter; select -assert-none t:darch_icache; select -assert-count 1 t:$rom; select -assert-count 1 t:$bank0; select -assert-count 1 t:$bank1"
}
for dir in "$out" "$out/timing"; do
  for top in Soc SocWithMaster; do check_structure "$dir" "$top"; done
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
python3 -B "$d/amo_vectors.py" > "$out/amo_vectors.S"
run_case() {
  local dir=$1 variant=$2 mhz=$3 top=$2 half work=$1/$3/$2
  local -a asmFlags=() simFlags=() flags=()
  mkdir -p "$work"
  if [[ $dir == "$out/timing" ]]; then
    flags+=(-DMMIO_PIPELINE)
    asmFlags+=(--defsym MMIO_SLICE=1)
  fi
  if [[ $variant == SocWriteStall ]]; then
    top=Soc
    simFlags+=(+stallB)
    asmFlags+=(--defsym STALL_B=1)
  fi
  if [[ $top == Soc ]]; then
    asmFlags+=(--defsym DMA_TEST=1)
  else
    flags+=(-DSECOND_MASTER)
    if [[ $mhz == 80 ]]; then simFlags+=(+reset_b_last); fi
  fi
  "${prefix}as" -march=rv32ia_zicsr -mabi=ilp32 -I "$out" -I "$rcc" -I "$d" -I "$d/io" -I Peripheral/spinal/Peripheral/SysControl/test -I Peripheral/spinal/Peripheral/Event/test -I Peripheral/spinal/Peripheral/Crc/test -I Peripheral/spinal/Peripheral/Wwdg/test -I Peripheral/spinal/Peripheral/Dma/test "${asmFlags[@]}" "$d/atim.S" -o "$work/firmware.o"
  "${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x20000000 "$work/firmware.o" -o "$work/firmware.elf"
  "${prefix}objcopy" -O binary --gap-fill 0 --pad-to 0x20004000 "$work/firmware.elf" "$work/firmware.bin"
  test "$(stat -c%s "$work/firmware.bin")" = 16384
  od -An -v -t x4 --endian=little "$work/firmware.bin" > "$work/firmware.hex"
  od -An -v -t x1 "$work/firmware.bin" > "$work/flash.hex"
  half=$(awk -v mhz="$mhz" 'BEGIN {print 500/mhz}')
  iverilog -g2012 -I"$d" -I"$rcc" -IPeripheral/spinal/Peripheral/Dma/test "${flags[@]}" -s atim_soc_tb -o "$work/run" "$d/atim_soc_tb.sv" "$d/mmio_monitor.sv" "$rcc/icg.v" Peripheral/spinal/target/boot/rom.v "$sram0.v" "$sram1.v" "$dir/$mhz/$top.v" "$out/cpu.v"
  (cd "$work" && timeout 300 vvp run +half="$half" +mmio_seed="${MMIO_SEED:-ec053$mhz}" "${simFlags[@]}")
}

# Isolate each variant's firmware and collect failures even in parallel runs.
jobs=${SOC_JOBS:-1}
[[ $jobs =~ ^[1-9][0-9]*$ ]] || { echo 'SOC_JOBS must be positive' >&2; exit 2; }
pids=() logs=() rc=0
collect_case() {
  local log=${logs[0]}
  if ! wait "${pids[0]}" || ! grep -q '^PASS Soc Darch' "$log" ||
      { [[ $log == */SocWithMaster.log ]] && ! grep -q '^PASS dual host:' "$log"; }; then
    echo "FAILED $log" >&2
    rc=1
  fi
  printf '\n%s\n' "$log"
  cat "$log"
  pids=("${pids[@]:1}") logs=("${logs[@]:1}")
}
for dir in "$out" "$out/timing"; do
  for variant in Soc SocWithMaster SocWriteStall; do
    for mhz in 50 80 100; do
      if [[ $variant == SocWriteStall && $mhz != 100 ]]; then continue; fi
      log=$dir/$mhz/$variant.log
      run_case "$dir" "$variant" "$mhz" >"$log" 2>&1 &
      pids+=("$!") logs+=("$log")
      if (( ${#pids[@]} >= jobs )); then collect_case; fi
    done
  done
done
while (( ${#pids[@]} )); do collect_case; done
exit "$rc"

#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
d=Soc/test/expansion
out=$PWD/target/expansion
sbt 'runMain CPU_TEST.Soc.ExpansionRegression'
python3 - "$out/routes.svh" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(',\n'.join(f'.function_{i}_o(sources[{i}]),.function_{i}_oen(en[{i}]),.function_{i}_i(feedback[{i}])' for i in range(99))+'\n')
PY
for pins in 1 8 15 16 17 32 37; do
  iverilog -g2012 -ISoc/test/io -DMHZ=100 -DPINS=$pins -s tb -o "$out/pins" "$d/pins.sv" "$out/pins$pins/AxiLite4Mux.v"
  timeout 30 vvp "$out/pins"
done
for mhz in 50 80 100; do
  for unit in irq rcc dma mux event; do
    top=tb; tb=$d/$unit.sv; extra=()
    case $unit in
      irq) mod=IrqGroups;;
      event) mod=AxiLite4Event;;
      rcc) mod=AxiLite4Rcc;extra=(Peripheral/Rcc/test/icg.v);;
      mux) mod=AxiLite4Mux;;
      dma) mod=DmaController;top=dma_tb;tb=Peripheral/Dma/test/dma_tb.sv;;
    esac
    rtl=$out/$mhz/$mod.v
    iverilog -g2012 -ISoc/test/io -I"$d" -I"$out" -DMHZ=$mhz -DEXPANDED -s "$top" -o "$out/$unit" "$tb" "$rtl" "${extra[@]}"
    timeout 120 vvp "$out/$unit"
    if [[ $mhz == 100 ]]; then
      extraChecks=''
      if [[ $unit == rcc ]]; then extraChecks='select -assert-count 32 t:CKGTX1_9TSVT'; fi
      yosys -ql "$out/$unit.log" -p "read_verilog -sv ${extra[*]} $rtl; hierarchy -check -top $mod; proc; opt; check -assert; select -assert-none t:\$dlatch; $extraChecks"
    fi
  done
done

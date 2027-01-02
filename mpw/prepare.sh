#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$PWD/Peripheral/spinal/target/mpw
mkdir -p "$out/rtl" "$out/pll"
rev=ada5bed6c7997c6737af173830a23ab1b43caf19
# Accept an existing authorized checkout, otherwise fetch only the pinned public views.
while read -r hash file; do
  dest=$out/pll/$file
  mkdir -p "$(dirname "$dest")"
  if [[ ! -f $dest ]]; then
    if [[ -n ${ICS55_PLL_ROOT:-} ]]; then
      cp "$ICS55_PLL_ROOT/$file" "$dest.tmp"
    else
      curl --retry 3 -fsSL "https://raw.githubusercontent.com/openecos-projects/ics55_ecos_pll/$rev/$file" -o "$dest.tmp"
    fi
    echo "$hash  $dest.tmp" | sha256sum -c -
    mv "$dest.tmp" "$dest"
  fi
done <mpw/pll.sha256
(cd "$out/pll" && sha256sum -c -) <mpw/pll.sha256
Ecosip/fetch-sram.sh
case ${1:-} in
  --views) Ecosip/fetch-rom.sh; exit 0 ;;
  '') boot/build.sh; generator=GenerateMpw ;;
  --logic) boot/build.sh --logic; generator=GenerateLogicBoot ;;
  --timing) boot/build.sh; generator=GenerateMpwPwm ;;
  *) echo 'Usage: mpw/prepare.sh [--logic|--views|--timing]' >&2; exit 2 ;;
esac
sv2v --top=darch_cpu_flat core/{darch_decode_pkg,axi_if,darch_adder,darch_div,darch_lzc,darch_mul,darch_qtab,darch_alu,darch_arbiter,darch_csr,darch_exu,darch_gpr,darch_idu,darch_ifu,darch_lsu,darch_cpu}.sv Peripheral/spinal/BlackBox/rtl/darch_cpu_flat.sv >"$out/rtl/cpu.v"
Peripheral/spinal/BlackBox/rtl/irq-flat.sh >>"$out/rtl/cpu.v"
(cd Peripheral/spinal && flock target/c8-sbt.lock sbt "runMain CPU_TEST.Soc.$generator")
if [[ $generator == GenerateMpwPwm ]]; then
  cp "$out/rtl/cpu.v" "${out}-pwm/rtl/cpu.v"
fi

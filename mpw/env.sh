# Source from the repository root. Keep a configured system toolchain on PATH.
if [[ -f Peripheral/spinal/target/atim-tools/pr-env ]] && ! command -v iverilog >/dev/null; then
  source Peripheral/spinal/target/atim-tools/pr-env
fi
export ECC_PDK_ROOT=${ECC_PDK_ROOT:-$HOME/PDK/icsprout55-pdk}
_svt=$ECC_PDK_ROOT/IP/STD_cell/ICsprout55_SC9T_BASIC_SVT/liberty
export LIBERTY=${LIBERTY:-$_svt/ICsprout55_9TSVT_ss_v1p08_125c_basic_nldm.lib}
export FAST_LIBERTY=${FAST_LIBERTY:-$_svt/ICsprout55_9TSVT_ff_v1p32_-40c_basic_nldm.lib}
unset _svt
export PYTHONDONTWRITEBYTECODE=1

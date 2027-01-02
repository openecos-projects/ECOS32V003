#!/usr/bin/env bash
# Optional Linux x86-64 toolchain for the validated ICS55 v2 flow. No sudo.
set -euo pipefail
cd "$(dirname "$0")/../.."
source mpw/env.sh
[[ $(uname -sm) == 'Linux x86_64' ]] || { echo 'Use your own ECC toolchain on this platform.' >&2; exit 1; }
[[ -f $ECC_PDK_ROOT/VERSION && $(head -1 "$ECC_PDK_ROOT/VERSION") == ics55-v2 ]] || {
  echo 'Set ECC_PDK_ROOT to an unpacked ICS55 v2 PDK. See README.md.' >&2; exit 1;
}
base=$PWD/Peripheral/spinal/target/mpw/validation
mkdir -p "$base"
install_release() {
  local name=$1 url=$2 hash=$3 archive=$base/$1.tgz
  if [[ ! -f $archive ]]; then
    curl -fsSL --retry 3 "$url" -o "$archive.part"
    echo "$hash  $archive.part" | sha256sum -c -
    mv "$archive.part" "$archive"
  else
    echo "$hash  $archive" | sha256sum -c -
  fi
  mkdir -p "$base/$name"
  tar -xzf "$archive" -C "$base/$name"
}
install_release ecc https://github.com/openecos-projects/ecc/releases/download/v0.2.0-alpha.1/ecc-cli-linux-x86_64.tar.gz a1590f2112b6e49ec894237dec34a4aeb27edc981507713550864f62e23339ce
install_release oss https://github.com/YosysHQ/oss-cad-suite-build/releases/download/2026-12-28/oss-cad-suite-linux-x64-20261228.tgz a53bd7a7a214228a779a950a3f898351da4f3382627d38e610020d1ec5f5b4e1
export CHIPCOMPILER_OSS_CAD_DIR=$base/oss/oss-cad-suite
export PATH="$base/ecc:$CHIPCOMPILER_OSS_CAD_DIR/bin:$PATH"
mpw/validation/tools.sh
{
  printf 'export CHIPCOMPILER_OSS_CAD_DIR=%q\n' "$CHIPCOMPILER_OSS_CAD_DIR"
  printf 'export PATH=%q:%q:$PATH\n' "$base/ecc" "$CHIPCOMPILER_OSS_CAD_DIR/bin"
  printf 'export ECC_PDK_ROOT=%q\n' "$ECC_PDK_ROOT"
  printf 'source %q\n' "$base/tools/env"
} >"$base/ecc-env"
echo "source $base/ecc-env"

#!/usr/bin/env bash
# Add the matching CPU tools to a local ECC 0.2.0a1 installation. No sudo.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${CHIPCOMPILER_OSS_CAD_DIR:?Load ECC and OSS CAD Suite first}"
out=$PWD/Peripheral/spinal/target/mpw/validation/tools
mkdir -p "$out/cairo-libs"
get_tool() {
  local package=$1 repo=$2 version=$3 file=$4 expected=$5
  local archive=$out/$package.tgz
  if [[ ! -e $archive ]]; then
    curl -fsSL --retry 3 "https://github.com/openecos-projects/$repo/releases/download/v$version/$file" -o "$archive.part"
    mv "$archive.part" "$archive"
  fi
  echo "$expected  $archive" | sha256sum --check -
  mkdir -p "$out/$package"
  tar -xzf "$archive" -C "$out/$package" --strip-components=1
}
get_tool sizer ecc-sizer 0.2.0-alpha.1 ecc-sizer-0.2.0-alpha.1-linux-x64.tar.gz 592f9d1ac6759dd0027a9722a928076125ca9500a1b618190d4a290628da80d4
get_tool kepler-formal kepler-formal 0.5.0-nightly.20260929 kepler-formal-0.5.0-nightly.20260929-linux-x86_64.tar.gz 1e8ed98e1a635bc21497b63a89cf96410a7a5489d016ea29e7da69c96d9673ae
printf 'export CHIPCOMPILER_ECC_SIZER_ROOT=%q\nexport CHIPCOMPILER_KEPLER_FORMAL_ROOT=%q\n' "$out/sizer" "$out/kepler-formal" > "$out/env"
printf 'export PATH=%q:%q:$PATH\n' "$out/sizer/bin" "$out/kepler-formal" >>"$out/env"
source "$out/env"
ecc version
# Prefer host libraries. The OSS CAD fontconfig build requires glibc 2.38.
if ecc doctor --plain >"$out/doctor.log" 2>&1; then
  cat "$out/doctor.log"
else
  cat "$out/doctor.log" >&2
  grep -q 'component=dreamplace status=fail' "$out/doctor.log" || exit 1
  for lib in libXrender.so.1 libfontconfig.so.1 libpixman-1.so.0 libxcb-render.so.0 libxcb-shm.so.0; do
    test -r "$CHIPCOMPILER_OSS_CAD_DIR/lib/$lib"
    ln -sfn "$CHIPCOMPILER_OSS_CAD_DIR/lib/$lib" "$out/cairo-libs/$lib"
  done
  printf 'export LD_LIBRARY_PATH=%q${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}\n' "$out/cairo-libs" >>"$out/env"
  export LD_LIBRARY_PATH="$out/cairo-libs${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  ecc doctor --plain
fi

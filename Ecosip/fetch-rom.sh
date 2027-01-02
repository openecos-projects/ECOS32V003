#!/usr/bin/env bash
# Official zero-code timing and simulation views. Keep the ISP image separate.
set -euo pipefail
cd "$(dirname "$0")"
name=ics55_ecos_rom_1024x32_m8_b1
if [[ ! -d $name ]]; then
  work=$(mktemp -d ./rom-download.XXXXXXXX)
  trap 'rm -rf "$work"' EXIT
  tag=5a52792e438818b00ae9b9c1d79eebb735425eecfce6198daf0be2409cac0ba4
  curl -fLsS --retry 3 "https://github.com/openecos-projects/ics55_ecos_rom/releases/download/rom-v1-$tag/$name.tar.gz" -o "$work/rom.tgz"
  echo "27f4250e4f1c9e45bdbf4e19f70d37d8c601e158fd9e4a8e095b4a49c525aed4  $work/rom.tgz" | sha256sum -c -
  tar -xzf "$work/rom.tgz" -C "$work"
  mv -T "$work/$name" "$name"
fi
for view in verilog/${name}_{core,stub}.v lef/$name.lef lib/${name}_{ss1p08v125ccmax,ff1p32vm40ccmin}.lib; do
  test -s "$name/$view" || { echo "Missing $name/$view" >&2; exit 1; }
done

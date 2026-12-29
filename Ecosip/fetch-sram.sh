#!/usr/bin/env bash
# Fetch the ECOS Factory generated views without replacing local macros.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d ./sram-download.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
fetch_macro() {
  local name=ics55_ecos_sram_${1}x32_m8 tag=$2 sha=$3
  if [[ -d $name ]]; then
    test -s "$name/verilog/$name.v" && test -s "$name/verilog/${name}_stub.v" && test -s "$name/lef/$name.lef" || {
      echo "Incomplete local macro: $name" >&2; exit 1;
    }
    return
  fi
  curl -fLsS --retry 3 "https://github.com/openecos-projects/ics55_ecos_sram/releases/download/sram-v1-$tag/$name.tar.gz" -o "$work/$name.tar.gz"
  echo "$sha  $work/$name.tar.gz" | sha256sum -c -
  tar -xzf "$work/$name.tar.gz" -C "$work"
  mv -T "$work/$name" "$name"
}
fetch_macro 2048 74bf8d8151ec0d2ecba03c6feb004b83df1a4d7878bcca780ddf82160b371e94 e5d0554155084c3624a16aff5e6df5f89ce3367274aeeff469b74ff443e0c1c0
fetch_macro 3072 d811c333f8c773be0bb57b81916e840b869ad939e5517b23773b8c02c9cf477c 55db09bca574ca369182848dbcfa9d386bbcd88fb48c876eecd927b04bf1a723

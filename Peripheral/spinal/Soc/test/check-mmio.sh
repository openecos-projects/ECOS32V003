#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p target/mmio-guard
flock target/c8-sbt.lock sbt 'runMain CPU_TEST.Soc.GenerateMmioGuardProof'
for task in prove cover; do
  sby -f -d "target/mmio-guard/$task" Soc/test/mmio_guard.sby "$task"
done

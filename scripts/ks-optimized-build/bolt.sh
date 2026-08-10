#!/bin/bash
# Optional BOLT post-link pass on top of build_optimized.sh output.
# Uses instrumentation mode (works without LBR/branch-stack sampling support).
# Measured extra gain on the official suites: tpch 1.04x, tpcds 1.03x,
# imdb/JOB 1.22x, h2oai 1.02x, clickbench 1.02x (interleaved A/B vs the PGO build).
#
# Requirements: llvm-bolt-18, merge-fdata-18, and libbolt_rt_instr.a
# (Ubuntu: apt install bolt-18; if BOLT reports "library not found:
#  /usr/lib/libbolt_rt_instr.a", symlink it from /usr/lib/llvm-18/lib/).
# Usage: scripts/ks-optimized-build/bolt.sh [BUILD_DIR_NAME]
set -eu
NAME="${1:-optimized}"
case "$NAME" in
  ''|*[!A-Za-z0-9._-]*) echo "invalid build name '$NAME' (allowed: A-Za-z0-9._-)" >&2; exit 1;;
esac
cd "$(dirname "$0")/../.."
B="build/${NAME}/benchmark/benchmark_runner"
OUT="build/${NAME}/benchmark/benchmark_runner.bolt"
FD="$PWD/build/${NAME}-bolt-fdata"
rm -rf "$FD"; mkdir -p "$FD"

llvm-bolt-18 -instrument "$B" -o "$B.inst" \
  --instrumentation-file="$FD/prof.fdata" --instrumentation-file-append-pid
# Training is best-effort (a failed suite only degrades the profile), but never
# fail silently: report which suite failed so a bad profile is noticed.
train() {
  local suite="$1"; shift
  local status=0
  "$B.inst" "$suite" "$@" 2>/dev/null >/dev/null || status=$?
  if [ "$status" -ne 0 ]; then
    echo "WARNING: BOLT training run failed for suite '$suite' (exit $status); profile may be incomplete" >&2
  fi
}
train 'benchmark/tpch/sf1/.*' --timed-runs 1
train 'benchmark/micro/(aggregate|join|string)/.*' --timed-runs 1
merge-fdata-18 "$FD"/prof.fdata.* > "$FD/merged.fdata"
llvm-bolt-18 "$B" -o "$OUT" -data="$FD/merged.fdata" \
  -reorder-blocks=ext-tsp -reorder-functions=cdsort -split-functions \
  -split-all-cold -icf=1 -use-gnu-stack
rm -f "$B.inst"
echo "OK: $OUT"

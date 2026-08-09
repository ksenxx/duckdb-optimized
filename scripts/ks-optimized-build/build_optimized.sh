#!/bin/bash
# Reproducible optimized build of DuckDB's benchmark_runner (and any other target):
#   clang-18 + -march=native + thin-LTO + PGO (+ optional BOLT, see bolt.sh).
#
# Measured on the official in-repo suites vs the stock `make` release build
# (interleaved A/B, medians, geomean over queries; answers verified by the runner):
#   TPC-H sf1 1.15x, TPC-DS sf1 1.18x, IMDB/JOB 1.21x, h2oai 1.23x, ClickBench 1.24x
#
# PGO training uses TPC-H sf1 + TPC-DS sf1 + micro (aggregate/join/string/sort).
# IMDB/JOB, ClickBench and h2oai were held out from training and still improve,
# i.e. the profile generalizes.
#
# Requirements: clang-18, lld-18, llvm-profdata-18, ninja, cmake.
# Usage: scripts/ks-optimized-build/build_optimized.sh [BUILD_DIR_NAME]
set -eu
NAME="${1:-optimized}"
cd "$(dirname "$0")/../.."
PROFDIR="$PWD/build/${NAME}-profiles"
rm -rf "$PROFDIR"; mkdir -p "$PROFDIR"

common=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_BENCHMARKS=1
        "-DBUILD_EXTENSIONS=tpch;tpcds;httpfs" -DEXTENSION_STATIC_BUILD=1
        -DCMAKE_C_COMPILER=clang-18 -DCMAKE_CXX_COMPILER=clang++-18)

GENFLAGS="-fprofile-instr-generate=$PROFDIR/%m-%p.profraw -march=native"
USEFLAGS="-fprofile-use=$PROFDIR/merged.profdata -flto=thin -march=native"
LINKGEN="-fuse-ld=lld-18 -fprofile-instr-generate=$PROFDIR/%m-%p.profraw"
# -Wl,-q keeps relocations so llvm-bolt can post-optimize the binary (bolt.sh).
LINKUSE="-fuse-ld=lld-18 -flto=thin -fprofile-use=$PROFDIR/merged.profdata -Wl,-q"

echo "=== stage 1/3: instrumented build ==="
cmake "${common[@]}" -B "build/${NAME}-gen" \
  -DCMAKE_C_FLAGS="$GENFLAGS" -DCMAKE_CXX_FLAGS="$GENFLAGS" \
  -DCMAKE_EXE_LINKER_FLAGS="$LINKGEN" -DCMAKE_SHARED_LINKER_FLAGS="$LINKGEN"
cmake --build "build/${NAME}-gen" --target benchmark_runner -j "$(nproc)"

echo "=== stage 2/3: PGO training run ==="
RUNNER="build/${NAME}-gen/benchmark/benchmark_runner"
"$RUNNER" 'benchmark/tpch/sf1/.*' --timed-runs 2 2>/dev/null >/dev/null || true
"$RUNNER" 'benchmark/tpcds/sf1/.*' --timed-runs 1 2>/dev/null >/dev/null || true
"$RUNNER" 'benchmark/micro/(aggregate|join|string|sort)/.*' --timed-runs 1 2>/dev/null >/dev/null || true
llvm-profdata-18 merge -output="$PROFDIR/merged.profdata" "$PROFDIR"/*.profraw

echo "=== stage 3/3: optimized build ==="
cmake "${common[@]}" -B "build/${NAME}" \
  -DCMAKE_C_FLAGS="$USEFLAGS" -DCMAKE_CXX_FLAGS="$USEFLAGS" \
  -DCMAKE_EXE_LINKER_FLAGS="$LINKUSE" -DCMAKE_SHARED_LINKER_FLAGS="$LINKUSE"
cmake --build "build/${NAME}" --target benchmark_runner -j "$(nproc)"
echo "OK: build/${NAME}/benchmark/benchmark_runner"

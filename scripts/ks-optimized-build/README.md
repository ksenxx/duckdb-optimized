# ks-optimized-build

> **Note:** this branch is an unofficial, experimental fork of
> [duckdb/duckdb](https://github.com/duckdb/duckdb). It is not affiliated with
> or endorsed by the DuckDB Foundation. It modifies the vendored RE2 regex
> engine and produces host-specific (`-march=native`) binaries.

A reproducible pipeline that makes this DuckDB tree measurably faster on the
official in-repo benchmark suites, without touching any benchmark query, data,
or setting.

## What it does

1. `build_optimized.sh [name]` — builds `benchmark_runner` with
   clang-18, `-march=native`, thin-LTO, and profile-guided optimization
   (3-stage: instrumented build → training run on TPC-H sf1 + TPC-DS sf1 +
   micro aggregate/join/string → optimized rebuild). The binary keeps
   relocations (`-Wl,-q`) so BOLT can run afterwards.
2. `bolt.sh [name]` — optional llvm-bolt post-link layout pass
   (instrumentation mode; no LBR needed). BOLT trains on TPC-H sf1 + micro
   aggregate/join/string only.

## Measured results

Interleaved A/B (ABAB, 2×5 timed runs per side, pooled medians, geomean over
queries, quiet 32-core machine, answers verified by `benchmark_runner`) versus
the stock `make` release build (gcc 13, `-O3`, portable ISA), including the
regexp source optimizations on this branch:

| Suite            | Geomean speedup |
|------------------|-----------------|
| TPC-H sf1        | 1.15x           |
| TPC-DS sf1       | 1.18x           |
| IMDB (JOB)       | 1.21x           |
| h2oai            | 1.23x           |
| ClickBench       | 1.24x           |

Notable per-query: ClickBench q28 (regexp_replace-heavy) improves **~1.73x**
in the final stack (1.79x from the source-level regexp changes alone).

Methodology notes:

- PGO trains on TPC-H/TPC-DS/micro and BOLT on TPC-H/micro only; IMDB,
  ClickBench and h2oai are held out and still improve, so the profile
  generalizes and the numbers are not overfit to the training workload.
- ClickBench q24 fails the runner's answer verification identically in the
  stock build (pre-existing upstream nondeterminism) and is excluded on both
  sides.
- `-march=native` binaries are not portable across CPU generations; drop the
  flag (or use `-march=x86-64-v3`) for distributable builds at a small cost.

## Requirements

Ubuntu 24.04: `apt install clang-18 lld-18 llvm-18 llvm-18-tools bolt-18 ninja-build`.
If BOLT reports `library not found: /usr/lib/libbolt_rt_instr.a`, symlink it
from `/usr/lib/llvm-18/lib/libbolt_rt_instr.a`.

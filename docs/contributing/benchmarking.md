# Benchmarking

```sh
zig build run-bench -Doptimize=ReleaseFast 2>&1 | tee bench.txt
sh tools/ci/check_bench.sh bench.txt
```

Compare the same machine, workload, compiler and optimization mode. Use repeated runs and report variation. The CI checker uses broad limits: despawn 400 types ≤200 ns/entity, scene propagation ≤20 ms, command apply ≤1500 ns/entity, idle incremental propagation ≤1 ms, parallel speedup ≥1.3x on runners with at least four cores. These are guardrails, not performance guarantees. Measure representative gameplay as well as microbenchmarks. Do not present historic cloud-container results as current hardware performance.

## See also

- [Readme](README.md)

## Source reference

- [benchmarks/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/benchmarks/main.zig)
- [tools/ci/check_bench.sh](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/ci/check_bench.sh)

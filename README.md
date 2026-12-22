# Enzyme Fortran benchmarks

This repository collects a variety of benchmarks for Enzyme's Fortran support. The paper that reports these numbers is a separate checkout (Overleaf) that may sit at `paper/` in a working tree; `paper/` is not part of this branch, and `bench.sh` creates the directory when writing generated tables there. References to `paper/main.tex` and `paper/table_*.tex` below point into that checkout.

## Dependencies

- **Enzyme**: a build configured with `-DENZYME_FORTRAN=ON`, which provides
  the `LLVMEnzyme` plugin and the Fortran `enzyme` module. The benchmarks that
  let flang run Enzyme also need `-DENZYME_FLANG=ON` (the `FlangEnzyme` plugin
  and its config file), and the OpenAD benchmarks, which link with full LTO,
  additionally need the `LLDEnzyme` plugin and `ld.lld`.
- **LLVM**: the LLVM that Enzyme was built against, with flang, `FileCheck`
  and `lit`.
- **Downloaded or bundled by the build**:
  - [SUNDIALS](https://github.com/LLNL/sundials), the pinned
    `dependencies/sundials` submodule, built by CMake (or an existing install
    via `SUNDIALS_PREFIX`).
  - [OpenAD/F](https://www.mcs.anl.gov/OpenAD/) examples, from the
    `OpenAD_2014-03-15.tgz` snapshot downloaded at configure time
    (`-DBENCH_OPENAD=OFF` skips it).
- **System libraries**: [netCDF-Fortran](https://github.com/Unidata/netcdf-fortran)
  (with netCDF-C) for the OpenAD shallow water benchmark, found by CMake; the
   benchmark is unsupported without it.

## Version pinning

The numbers in the paper (`paper/main.tex`, section "Benchmarks") were produced at the pins below. The lit suite itself only needs an Enzyme build tree (see Dependencies), but reproducing the paper's tables and figures means using these versions.

- **Enzyme**: `5ac414616c` (branch `fiats-bench` of EnzymeAD/Enzyme) for the Fiats benchmarks, and `92793f443c` (branch `vc/perf-study-main`) for the SUNDIALS and MITgcm benchmarks, as stated in the paper.
- **LLVM/flang**: `4833d6de9c` on branch `vc/enzyme-ci-thinlto-imports-ab81f6f7` of `vchuravy/llvm-project` (LLVM main plus two ThinLTO import fixes), pinned in `mitgcm/toolchain/toolchain.lock`.
- **SUNDIALS**: the `dependencies/sundials` submodule at `312fc0f3` (v7.9.0), built by CMake, or an existing install via `-DSUNDIALS_PREFIX`.
- **Fiats**: the `fiats-enzyme` submodule on branch `enzyme-backprop-timing` (`a44d545b`, the Enzyme version) and the `fiats-main` submodule on branch `main-timing` (`9385257`, the reference), overridable with `-DFIATS_PREFIX` / `-DFIATS_MAIN_PREFIX`.
- **OpenAD/F**: the `OpenAD_2014-03-15.tgz` snapshot, downloaded at configure time and checked by SHA-256.
- **MITgcm and its AD tools**: EnzymeAD/MITgcm tag `2026-12-11` (`30fd327c3f`; the paper's runs used `e79b34e6da`, which has the same tree), Tapenade 3.16, TAF 6.8.11, netCDF-C 4.9.3 and netCDF-Fortran 4.6.2 — all pinned in `mitgcm/toolchain/toolchain.lock` and recorded in every MITgcm result JSON.

All Fortran code was compiled with LLVM flang at `-O3`, except the SUNDIALS examples (`-O2`, no LTO); Enzyme was loaded through the `FlangEnzyme-<ver>.cfg` config file, applied at link time with ThinLTO for Fiats and MITgcm and during compilation for SUNDIALS (see the paper, section "Benchmarks").

## Building

The benchmarks are driven by LLVM's [lit](https://llvm.org/docs/CommandGuide/lit.html)
test runner, configured via CMake. Point the build at an Enzyme build tree
(with `-DENZYME_FORTRAN=ON`) and at the LLVM that Enzyme was built against:

```sh
cmake -G Ninja -S . -B build \
  -DCMAKE_Fortran_COMPILER=flang \
  -DLLVM_DIR="$(spack find --format '{prefix}' llvm)/lib/cmake/llvm" \
  -DEnzyme_BINARY_DIR=../enzyme/build/flang
```

## Running

```sh
RUN_TESTS=1 ./build.sh        # or: cmake --build build --target bench-enzyme-fortran
```

By default `build.sh` only configures and builds the dependencies; set
`RUN_TESTS=1` to also run the lit suite. The suite is also registered with
CTest, so `ctest --test-dir build` works too.

Each benchmark is a `.f90` file under `benchmarks/` carrying `! RUN:` /
`! CHECK:` lit directives. The lit configuration provides the same
substitutions as Enzyme's own Fortran tests (`%fc`, `%loadFortran`,
`%loadEnzyme`, `%enzyme`, `%loadFlangEnzyme`, `%opt`, `%FileCheck`, ...), so
benchmarks can pipe flang-emitted IR through `opt` with Enzyme loaded, or let
flang run Enzyme directly via the FlangEnzyme plugin (`REQUIRES: flangenzyme`).

### Timing benchmarks

The Fortran program itself times repeated calls with `system_clock` (repetition count passed as the first command-line argument: default 5 for the SUNDIALS benchmarks — the five repetitions reported in the paper — and 9 for the `square` and OpenAD benchmarks) and prints average/minimum wall times and the adjoint/primal ratio, e.g.:

```
repetitions: 5
primal average wall time (ms):     0.000038
adjoint average wall time (ms):     0.000027
primal minimum wall time (ms):     0.000026
adjoint minimum wall time (ms):     0.000026
average adjoint / primal time ratio:   0.7185
```

The lit `RUN:` line compiles the benchmark with Enzyme loaded, runs it, and
`FileCheck`s the printed timings.

The helper script `bench.sh` runs the compiled benchmarks directly from their lit `Output` directories. It discovers every benchmark automatically and accepts name filters (`./bench.sh bratu`) and a repetition count (`-r/--repetitions N`, default 5, matching the five repetitions of the paper). See `./bench.sh --help`.

For reproducible timings, `bench.sh` runs every benchmark with address
sanitizers off, link-time randomization (ASLR) disabled (`LD_BIND_NOW=1`), and optional CPU binding: set `BENCH_TASKSET` to a CPU list to pin the benchmark
processes with `taskset`, e.g. `BENCH_TASKSET=0-7 ./bench.sh`. The SUNDIALS
dependency is also built with all of its sanitizer options explicitly off.

## Benchmarks

Every case lives in its own directory and has a `README.md` following the same template — what the case is, then `Layout`, `Pins`, `Running`, `Checks`, `What is measured` and `Paper outputs` (the tables/figures it feeds into the `paper/` checkout) — so the cases stay comparable.

| Case | Directory | Details |
|---|---|---|
| Square (motivating timing example) | `benchmarks/square/` | [README](benchmarks/square/README.md) |
| SUNDIALS (CVODE ODE examples) | `benchmarks/sundials/` | [README](benchmarks/sundials/README.md) |
| OpenAD/F examples (box model, driven cavity, shallow water) | `benchmarks/openad/` | [README](benchmarks/openad/README.md) |
| Fiats (learn-addition, learn-power-series, learn-saturated-mixing-ratio; run in the `fiats-enzyme` / `fiats-main` submodules) | `benchmarks/fiats/` | [README](benchmarks/fiats/README.md) |
| MITgcm adjoints (Enzyme, Tapenade, TAF; not part of the lit suite) | `mitgcm/` | [README](mitgcm/README.md) |

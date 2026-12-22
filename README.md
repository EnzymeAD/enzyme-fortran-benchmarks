# Enzyme Fortran benchmarks

This repository collects a variety of benchmarks for Enzyme's Fortran support.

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

The numbers in `paper/main.tex` (section "Benchmarks") were produced at the pins below. The lit suite itself only needs an Enzyme build tree (see Dependencies), but reproducing the paper's tables and figures means using these versions.

- **Enzyme**: `5ac414616c` (branch `fiats-bench` of EnzymeAD/Enzyme) for the Fiats benchmarks, and `92793f443c` (branch `vc/perf-study-main`) for the SUNDIALS and MITgcm benchmarks, as stated in `paper/main.tex`.
- **LLVM/flang**: `4833d6de9c` on branch `vc/enzyme-ci-thinlto-imports-ab81f6f7` of `vchuravy/llvm-project` (LLVM main plus two ThinLTO import fixes), pinned in `mitgcm/toolchain/toolchain.lock`.
- **SUNDIALS**: the `dependencies/sundials` submodule at `312fc0f3` (v7.9.0), built by CMake, or an existing install via `-DSUNDIALS_PREFIX`.
- **Fiats**: the `fiats-enzyme` submodule on branch `enzyme-backprop-timing` (`a44d545b`, the Enzyme version) and the `fiats-main` submodule on branch `main-timing` (`9385257`, the reference), overridable with `-DFIATS_PREFIX` / `-DFIATS_MAIN_PREFIX`.
- **OpenAD/F**: the `OpenAD_2014-03-15.tgz` snapshot, downloaded at configure time and checked by SHA-256.
- **MITgcm and its AD tools**: EnzymeAD/MITgcm tag `2026-12-11` (`30fd327c3f`; the paper's runs used `e79b34e6da`, which has the same tree), Tapenade 3.16, TAF 6.8.11, netCDF-C 4.9.3 and netCDF-Fortran 4.6.2 — all pinned in `mitgcm/toolchain/toolchain.lock` and recorded in every MITgcm result JSON.

All Fortran code was compiled with LLVM flang at `-O3`, except the SUNDIALS examples (`-O2`, no LTO); Enzyme was loaded through the `FlangEnzyme-<ver>.cfg` config file, applied at link time with ThinLTO for Fiats and MITgcm and during compilation for SUNDIALS (see `paper/main.tex`, section "Benchmarks").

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

### SUNDIALS benchmarks

The benchmarks under `benchmarks/sundials/` link against SUNDIALS' CVODE and
its Fortran module interface. The pinned `dependencies/sundials` submodule is
built automatically as part of the `bench-enzyme-fortran` target (CVODE only,
Fortran module interface on) and installed into the build tree; the lit
configuration exposes it through the `%sundialsFortran` (Fortran `.mod`
include path) and `%sundialsLibs` (link flags, with rpath) substitutions. To
use an existing SUNDIALS install instead, configure with
`-DSUNDIALS_PREFIX=/path/to/sundials/install` (built with
`-DBUILD_FORTRAN_MODULE_INTERFACE=ON`).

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

### OpenAD benchmarks

The benchmarks under `benchmarks/openad/` differentiate examples that ship
with the OpenAD/F tool, unmodified: a three-box ocean model (BoxModel), the
MINPACK-2 flow in a driven cavity (FDC), and wind-driven channel flow over a
sill (ShallowWater, the SWM case of Vlasenko, Köhl and Stammer, Comput. Phys.
Commun. 199, 2016). CMake downloads the last OpenAD snapshot
(`OpenAD_2014-03-15.tgz`, checked by SHA-256) into the build tree and lit
exposes its examples as `%openad`; configure with `-DBENCH_OPENAD=OFF` to skip
the download. Each benchmark checks its gradient against finite differences,
and the shallow water one also against the gradient OpenAD computed, before
timing it. They build with full LTO through FlangEnzyme's config file
(`REQUIRES: flangenzyme_lld`), and the shallow water benchmark needs
netCDF-Fortran.

### Fiats benchmarks

The benchmarks under `benchmarks/fiats/` run examples from the
[Fiats](https://github.com/EnzymeAD/fiats) neural-network library with
[fpm](https://fpm.fortran-lang.org/): three training examples (`learn-addition`,
`learn-power-series`, `learn-saturated-mixing-ratio`). The last one trains a
surrogate of the ICAR SB04 cloud-microphysics saturated-mixing-ratio function
— the `train-cloud-microphysics` proxy of the
[SEA-ISS-2025 paper notebook](https://ucar-sea.github.io/SEA-ISS-2025-Cloud-microphysics-training/notebooks/paper-notebook.html)
Differentiation happens at link time:
`-flto` via `--flag` and the Flang Enzyme config file (`FlangEnzyme-<ver>.cfg`)
passed to flang via `FPM_LDFLAGS=--config=...`, exposed to lit as
`%flangEnzymeConfig`, with the checkout
as `%fiats` (`-DFIATS_PREFIX`, default: the in-tree `fiats-enzyme` submodule on
the `enzyme-backprop-timing` branch), with the in-tree `fiats-main` submodule on `main-timing`
exposed as `%fiatsMain` (`-DFIATS_MAIN_PREFIX`) for the baseline comparison.

All fiats examples time themselves in-code with `system_clock` and always
write their timing out: they accept `--repetitions <n>` and
report average/minimum training wall time over that many `train()` calls. Each
example also appends a LaTeX table row (`<label> & <time (s)> \\`) to the file
given by the optional `--table-file`, the same approach as the SUNDIALS
benchmarks on the `sundials-rework` branch. For the timing comparison,
`bench.sh` therefore runs each fiats benchmark once in both in-tree submodules —
`FIATS_PREFIX` (default `./fiats-enzyme`, Enzyme version: `-flto` plus
the Flang Enzyme config) and `FIATS_MAIN` (default `./fiats-main`, reference: fiats `main`,
hand-coded back-propagation; the flags are passed explicitly rather than via
the `enzyme-lto` profile so the same command works on both branches), passing
`-r N` as `--repetitions N` and a scratch `--table-file` — then
combines the two rows per benchmark and writes a LaTeX table to
`paper/table_fiats.tex`:

```sh
./bench.sh fiats
```

All three fiats cases land in the same `paper/table_fiats.tex`, ordered
Addition, Power series, Surrogate. The optimisation level for all fiats
examples is selected with `-O`/`--opt-level` (default `-O3`).

## Benchmarks

- [x] Square
- [x] OpenAD (box model, driven cavity, shallow water)
- [x] SUNDIALS
- [x] Fiats (learn-addition, learn-power-series, learn-saturated-mixing-ratio)
- [x] MITgcm (Enzyme, Tapenade and TAF adjoints; see below)

### MITgcm benchmarks

The directory `mitgcm/` holds the harness behind the MITgcm numbers of the
paper: adjoints of MITgcm verification experiments built with Enzyme,
Tapenade and TAF from [EnzymeAD/MITgcm](https://github.com/EnzymeAD/MITgcm)
(tag `2026-12-11`), gradient checks, and timed runs on a Slurm cluster. It
has its own toolchain pins and scripts and is not part of the lit suite; see
[`mitgcm/README.md`](mitgcm/README.md).

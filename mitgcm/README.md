# MITgcm adjoints: Enzyme, Tapenade and TAF

This directory holds the harness behind the MITgcm numbers of the paper. It builds adjoints of MITgcm verification experiments with Enzyme (LLVM flang), Tapenade and TAF, checks their gradients, and measures run time and peak memory on a Slurm cluster. The paper's numbers come from nodes with 2× Xeon E5-2695 v3 and 62 GB, the node type of MITgcm-AD v2 (arXiv:2401.11952), which the paper compares with. It is separate from the lit suite of this repository: nothing here is built by CMake.

## Layout

    toolchain/toolchain.lock   pins
    toolchain/env.sh           paths and modules (source it)
    toolchain/fetch.sh         sources, venv with cmake/ninja/lit, Tapenade
    toolchain/submit.sh        Slurm jobs: LLVM, then Enzyme; NetCDF
    harness/config.json          experiments, variants, defaults
    harness/paper_runs.sh        the runs behind the paper's numbers
    harness/taf_runs.sh          the TAF runs, for a user with TAF
    harness/submit.py            submit build / gradient check / timed-run jobs
    harness/build.py             genmake2 + make for one (experiment, variant)
    harness/run.py               gradient check run or timed runs
    harness/measure.py           wall time, peak RSS, RSS timeline, tape files
    harness/verify.py            gradients of the variants must agree
    harness/collect.py           all timed runs -> results/runs.csv
    overlays/NAME.py           source changes made at build time (overlays/README.md)
    analysis/paper_numbers.py  results -> the paper's tables and figure

## Pins

`toolchain/toolchain.lock`:

- **MITgcm:** [EnzymeAD/MITgcm](https://github.com/EnzymeAD/MITgcm), tag `2026-12-11` (`30fd327c3f`). The paper's runs used `e79b34e6da`, which has the same tree, so the lock counts results of either commit.
- **LLVM:** `4833d6de9c`, branch `vc/enzyme-ci-thinlto-imports-ab81f6f7` of [vchuravy/llvm-project](https://github.com/vchuravy/llvm-project): LLVM main with two ThinLTO import fixes.
- **Enzyme:** `92793f443c`, branch `vc/perf-study-main` of [EnzymeAD/Enzyme](https://github.com/EnzymeAD/Enzyme).
- **Tapenade:** 3.16. It is not downloaded: pass an unpacked `tapenade_3.16` directory to `toolchain/fetch.sh`.
- **NetCDF:** netcdf-c 4.9.3 and netcdf-fortran 4.6.2, from release tarballs checked by SHA-256.

The branches can move; the commits in the lock are the pins.

## Running

Everything goes under `BENCH_ROOT`: `src/`, `build/`, `install/`, `venv/`, `work/` (MITgcm builds), `results/`, `logs/`. Fetching is light work for the login node. Every build and run is a Slurm job on an exclusive node.

    export BENCH_ROOT=/path/to/scratch/mitgcm-bench
    toolchain/fetch.sh /path/to/tapenade_3.16   # sources, venv, NetCDF tarballs
    toolchain/submit.sh                         # LLVM, then Enzyme and NetCDF
    . toolchain/env.sh

    harness/paper_runs.sh check    # builds and gradient checks
    harness/paper_runs.sh time     # timed runs, for the variants that passed
    harness/taf_runs.sh check      # TAF: needs a TAF licence (see below)
    harness/taf_runs.sh time

    # once the jobs are done, on a compute node
    python3 analysis/paper_numbers.py OUT_DIR

Each phase submits its jobs and returns. The `list`/`check`/`time` subcommand vocabulary matches `../bench.sh`, which drives the lit-suite cases the same way. `harness/paper_runs.sh list` prints the plan. Single steps can be submitted with `harness/submit.py` (`build`, `gate`, `check`, `run`, `all`; see its `--help`). `GNU_MODULE` names the environment module that provides GCC for the LLVM build. Set it empty to use the GCC in `PATH`.

### TAF

TAF is commercial and runs as a service (`staf`), so the TAF numbers come from a user with a TAF licence. `harness/taf_runs.sh` runs them in that user's `BENCH_ROOT`. It can use another user's toolchain and MITgcm tree read-only (`BENCH_SHARED_ROOT`). Point `paper_numbers.py` at the TAF results with `BENCH_TAF_ROOT`:

    BENCH_TAF_ROOT=/path/to/taf/bench-root python3 analysis/paper_numbers.py OUT_DIR

The TAF-generated code stays in that `BENCH_ROOT`; this repository contains none. For cs32x15 at 360 steps, every step in memory needs about 295 GB of static storage. MITgcm-AD v2 also needed multi-level checkpointing for this experiment. Our numbers use `CS32_NCHKLEV_2=8`: 8 segments of 45 steps, each held in memory (37 GB).

## Checks

Gradient checks run each set-up as shipped, with the gradient check on. `harness/verify.py` compares the cost function and the adjoint gradients between variants.

## What is measured

- **Timed runs** have the gradient check off (`useGrdchk=.FALSE.`), so an adjoint run is one forward and one reverse sweep. Each run is one warm-up and five repetitions: one process pinned to one core, run from a RAM disk (`defaults.run_root`). A table cell is the median wall time; overhead is the adjoint's median over the forward model's at the same step count.
- **Memory** is the peak resident set (`ru_maxrss`), plus the peak size of the tape files Tapenade writes to disk when its stack exceeds about 8 GiB. A 0.5 s timeline of the resident set is recorded too.

Each result is one JSON file. It records the node, the Slurm job, the pinned commits and the patches applied.

## Paper outputs

| In the paper | Variants | Steps | Produced by |
|---|---|---|---|
| Table 3: TAF, Tapenade and Enzyme on the experiments of MITgcm-AD v2's Table 3 | `fwd-flang`, `tafmem-flang`, `tapbin-flang`, `enzckpt-flang` | 100, 360, 60 | `harness/taf_runs.sh`, `harness/paper_runs.sh` |
| Table 4: overhead over the forward model, 17 experiments | `fwd-flang`, `tapbin-flang`, `enzckpt-flang` | the table row | `harness/paper_runs.sh` |
| Figure 2: global_ocean.cs32x15 wall time and peak memory as the run grows | `fwd-flang`, `tap-flang`, `tapbin-flang`, `enz-flang`, `enzckpt-flang` | 5 to 360 | `harness/paper_runs.sh` |
| Section 3.3 text: memory per step, Enzyme against Tapenade without checkpointing (1.84×, 1.36×) | `enz-flang`, `tapnock-flang` (lab_sea, global_oce_latlon.w_exf) | several | `harness/paper_runs.sh` |
| Section 3.3 text: our forward and TAF adjoint wall times | `fwd-flang`, `tafmem-flang` | 100, 360, 60 | as Table 3 (also in `table_tools.csv`) |

The variants (`harness/config.json`), all built with flang:

| Variant | Adjoint | Time loop |
|---|---|---|
| `fwd-flang` | none (forward model) | |
| `tap-flang` | Tapenade | Tapenade's default: each call of a time step is checkpointed |
| `tapbin-flang` | Tapenade | binomial checkpointing, 40 snapshots (MITgcm/MITgcm#1062) |
| `tapnock-flang` | Tapenade | no checkpointing of calls (`-defaultnocheckpoint`): the tape holds every step |
| `enz-flang` | Enzyme | not checkpointed: the tape holds every step |
| `enzckpt-flang` | Enzyme | binomial checkpointing, 40 snapshots (EnzymeAD/MITgcm#32) |
| `tafmem-flang` | TAF | every step in memory, as MITgcm-AD v2 tuned TAF; cs32x15 in 8 segments of 45 steps (two levels), to fit in 62 GB |

`analysis/paper_numbers.py` reads the results and writes the tables and the figure as CSV files for pgfplots and pgfplotstable: `table_tools.csv` (Table 3), `table_mitgcm.csv` (Table 4) and `cs32_scaling.csv` (Figure 2). `paper_pgf.tex` typesets them. `paper.json` holds every number, including those quoted in the text, and the gradient checks they rest on; the script also prints them.

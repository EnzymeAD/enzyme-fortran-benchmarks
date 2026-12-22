# Fiats benchmarks

Three training examples from the [Fiats](https://github.com/EnzymeAD/fiats) neural-network library, run with [fpm](https://fpm.fortran-lang.org/): `learn-addition`, `learn-power-series`, and `learn-saturated-mixing-ratio` (a surrogate of the ICAR SB04 cloud-microphysics saturated-mixing-ratio function — the `train-cloud-microphysics` proxy of the [SEA-ISS-2025 paper notebook](https://ucar-sea.github.io/SEA-ISS-2025-Cloud-microphysics-training/notebooks/paper-notebook.html)). Fiats hand-codes activation derivatives and the back-propagation chain rule; the `fiats-enzyme` checkout reimplements them with Enzyme to compare performance against the hand-coded reference.

## Layout

- `learn_addition.f90`, `learn_power_series.f90`, `learn_saturated_mixing_ratio.f90` — lit drivers (`cd %fiats` / `cd %fiatsMain`, run the fpm example in each checkout)
- `CMakeLists.txt` — registers the group and the fiats checkouts
- top-level `fiats-enzyme/`, `fiats-main/` — the two submodules the benchmarks actually run in

## Pins

`fiats-enzyme` submodule on branch `enzyme-backprop-timing` (`a44d545b`, the Enzyme version, exposed to lit as `%fiats`, `-DFIATS_PREFIX`), `fiats-main` submodule on `main-timing` (`9385257`, the reference, `%fiatsMain`, `-DFIATS_MAIN_PREFIX`). The paper's numbers were built with Enzyme `5ac414616c` (branch `fiats-bench`); see the top-level [README](../../README.md#version-pinning).

## Running

Differentiation happens at link time: `-flto` (ThinLTO by default, `FIATS_LTO` for `bench.sh`) via `--flag`, plus the Flang Enzyme config file (`FlangEnzyme-<ver>.cfg`, exposed as `%flangEnzymeConfig`, passed to flang at link time via `FPM_LDFLAGS=--config=...`). Run via the top-level lit suite (the `RUN:` lines pass `--repetitions 5 --epochs 10000`), or timed in both checkouts with `./bench.sh time fiats`, which passes its `--reps N` as `--repetitions N` to the examples, `--epochs $EPOCHS` if `EPOCHS` is set (otherwise each example's own default), and a scratch `--table-file`. The optimisation level is selected with `-O`/`--opt-level` (default `-O3`).

## Checks

The lit `CHECK:` lines `FileCheck` the printed `repetitions:` line; the paper additionally checks that the trained model weights of the reference and Enzyme implementations coincide to a tolerance of 1e-3 (the paper's `main.tex`).

## What is measured

All fiats examples time themselves in-code with `system_clock` and always write their timing out: `--repetitions <n>` reports average/minimum training wall time over that many `train()` calls, and each example appends a LaTeX table row (`<label> & <time (s)> \\`) to the optional `--table-file` — the same approach as the SUNDIALS benchmarks.

## Paper outputs

`paper/table_fiats.tex` (Table `tab:bench:fiats`), written by `bench.sh` into the `paper/` checkout from one row per checkout: rows ordered Addition, Power series, Surrogate, with reference and Enzyme seconds and the AD-vs-reference percentage. Figure `fig:bench:fiats:losses` (training loss curves of the Surrogate case, `paper/data/fiats/fiats-losses.tex` in the paper checkout, plotted as `paper/fiats_losses.png`).

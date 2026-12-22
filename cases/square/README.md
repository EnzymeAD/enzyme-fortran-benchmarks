# Square benchmark

A minimal timing benchmark: repeated calls to the primal `square(x) = x**2` and
its reference and Enzyme-based derivatives, printing average/minimum wall times
and ratios. It is the motivating example, not a paper number.

## Layout

- `square.f90` — the benchmark, a lit test (`! RUN:` / `! CHECK:`)
- `CMakeLists.txt` — registers it with the `bench-enzyme-fortran` lit suite

## Pins

No external dependencies; needs only the Enzyme build tree
(`-DENZYME_FORTRAN=ON`, and `-DENZYME_FLANG=ON` for the flang-plugin `RUN:`
line). See the top-level [README](../../README.md#version-pinning).

## Running

Via the top-level lit suite (`./bench.sh check`, or `RUN_TESTS=1 ./build.sh`) or
timed directly with `./bench.sh time square`. The `RUN:` line passes 9
repetitions; standalone the program defaults to 9 and accepts `[repetitions]`
as its first argument.

## Checks

`FileCheck` on the printed output; the program `error stop`s unless the primal,
reference and adjoint accumulators equal their expected values.

## What is measured

In-code `system_clock` timings of the primal, the reference derivative and the
Enzyme derivative, average/minimum over the repetitions.

## Paper outputs

None (motivating example).

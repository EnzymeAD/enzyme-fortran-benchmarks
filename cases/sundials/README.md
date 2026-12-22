# SUNDIALS benchmarks

ODE examples linking against SUNDIALS' CVODE and its Fortran module interface: two variants of the 1D Bratu equation (steady, solved with a Jacobian-free Newton iteration with CG; unsteady, implicit Euler timestepping, again Newton with CG) and the Robertson stiff-kinetics case with BDF, each either matrix-free (Jacobian-vector products computed by forward-mode Enzyme) or assembled (the reference uses analytical Jacobian formulae, Enzyme computes the entries by forward mode). Per the paper (`paper/main.tex` in the separate paper checkout): small (~100-line) Fortran modules driving SUNDIALS' API; the SUNDIALS codebase has ~184,000 lines of Fortran; forward mode throughout.

## Layout

- `bratu_steady.f90`, `bratu_unsteady_assembled.f90`, `bratu_unsteady_matrix_free.f90`, `robertson_cvode_assembled.f90`, `robertson_cvode_matrix_free.f90` — the benchmarks (lit tests)
- `CMakeLists.txt` — registers the group with the lit suite
- top-level `dependencies/sundials/` — the pinned SUNDIALS submodule, built by CMake as the `bench-sundials` ExternalProject (CVODE only, Fortran module interface on) and installed into the build tree

## Pins

SUNDIALS submodule at `312fc0f3` (v7.9.0); the paper's numbers used Enzyme `92793f443c` (see the top-level [README](../../README.md#version-pinning)). To use an existing SUNDIALS install instead, configure with `-DSUNDIALS_PREFIX=/path/to/sundials/install` (built with `-DBUILD_FORTRAN_MODULE_INTERFACE=ON`).

## Running

The lit configuration exposes the built SUNDIALS through `%sundialsFortran` (Fortran `.mod` include path) and `%sundialsLibs` (link flags, with rpath). Run via the top-level lit suite (`./bench.sh check`), or timed with `./bench.sh time sundials` (filters: `./bench.sh time bratu`, `./bench.sh time robertson`). Compiled at `-O2` without LTO, Enzyme applied during compilation.

## Checks

Reference and Enzyme implementations must both converge and the solution entries must agree to an absolute tolerance of 1e-5; Newton iteration counts coincide, Krylov counts may differ through floating-point path differences; for the assembled variants the reference and Enzyme-generated Jacobians must agree to an absolute tolerance of 1e-12 (the paper, section "Benchmarks"). The lit `CHECK:` lines `FileCheck` the printed timings.

## What is measured

In-code `system_clock` timing of repeated solver calls, printing average/minimum wall times for primal, reference and adjoint and the adjoint/primal ratio. The first command-line argument is the repetition count (default 5 — the five repetitions of the paper); an optional second argument is a table file the LaTeX row (`<label> & <time> \\`) is appended to.

## Paper outputs

`paper/table_sundials_jf.tex` (Table `tab:bench:sundials-jf`; Jacobian-free rows: `bratu_steady`, `bratu_unsteady_matrix_free`, `robertson_cvode_matrix_free`) and `paper/table_sundials_assembled.tex` (`bratu_unsteady_assembled`, `robertson_cvode_assembled`; currently commented out in the paper's `main.tex`), both written by `bench.sh` into the `paper/` checkout once all of their benchmarks have run.

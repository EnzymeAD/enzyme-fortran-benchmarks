# OpenAD benchmarks

Examples that ship with the OpenAD/F tool, differentiated unmodified: a
three-box ocean model (`box_model.f90`, BoxModel), the MINPACK-2 flow in a
driven cavity (`driven_cavity.f90`, FDC), and wind-driven channel flow over a
sill (`shallow_water.f90`, ShallowWater — the SWM case of Vlasenko, Köhl and
Stammer, Comput. Phys. Commun. 199, 2016).

## Layout

- `box_model.f90`, `driven_cavity.f90`, `shallow_water.f90` — the benchmarks
  (lit tests)
- `Inputs/` — input files the `RUN:` lines prepare (benchmarks that read input
  run in their `*.tmp.run` directory)
- `lit.local.cfg` — local lit configuration
- `CMakeLists.txt` — registers the group and downloads the OpenAD snapshot into
  the build tree

## Pins

The OpenAD/F `OpenAD_2014-03-15.tgz` snapshot, downloaded at configure time and
checked by SHA-256; skip with `-DBENCH_OPENAD=OFF`. Exposed to lit as `%openad`.
See the top-level [README](../../README.md#version-pinning).

## Running

Via the top-level lit suite (`./bench.sh check`), or timed with
`./bench.sh time openad` (filters: `./bench.sh time box`,
`./bench.sh time driven`, `./bench.sh time shallow`). They build with full LTO
through FlangEnzyme's config file (`REQUIRES: flangenzyme_lld`; needs the
`LLDEnzyme` plugin and `ld.lld`). The shallow water benchmark additionally needs
netCDF-Fortran (found by CMake; the benchmark is unsupported without it).

## Checks

Each benchmark checks its gradient against finite differences before timing it,
and the shallow water one also against the gradient OpenAD itself computed.

## What is measured

In-code `system_clock` timings; standalone the harness defaults to 9 repetitions
(first argument), `bench.sh` passes `--reps N` (default 5).

## Paper outputs

None currently — OpenAD is not among the paper's benchmark subsections.

# Source overlays

A variant with `"overlay": NAME` in `harness/config.json` builds with a
generated directory as the first `-mods` directory, before the code
directory of the experiment. `overlays/NAME.py` writes that directory at
build time (`work/EXPERIMENT/VARIANT/overlay`) from the pinned MITgcm tree,
so an overlay follows `MITGCM_REF` and stops the build if its anchors are
gone. The pinned MITgcm tree is not changed. build.json records the source
files used and the hashes of the files written.

- `tapenade-binomial-ckp` (Tapenade with loop checkpointing): MITgcm/MITgcm#1062
  (head 5bdbbe22b3). `the_main_loop.F` gets the directive `C$AD BINOMIAL-CKP`
  immediately before the time-stepping loop; `TAPENADE_OPTIONS.h` defines
  `ALLOW_TAPENADE_BINOMIAL_CKP` with at most 40 snapshots.
- `enzyme-time-loop-rule` (Enzyme with loop checkpointing): EnzymeAD/MITgcm#32.
  `CPP_OPTIONS.h` of the experiment with `#define ALLOW_ENZYME_TIME_LOOP_RULE`,
  identical to the PR's `code_enzckpt` where it has one (checked).
  Experiments with OBSFIT are skipped
  (the rule does not support it); ECCO and PROFILES are supported. The number of
  snapshots is set at run time: `run_env.ENZYME_CKPT_SNAPSHOTS` of the
  variant, 40 as for Tapenade.
- `taf-store-all` (TAF keeping every time step in memory, as MITgcm-AD v2
  tuned TAF for its Table 3): the experiment's `tamc.h` with
  `nchklev_1 = TAF_NCHKLEV_1` (set in the environment of the build, to the
  steps of the run: the inner level is static storage of that many steps),
  `nchklev_2 = TAF_NCHKLEV_2` (default 1) and the other levels 1. The
  variants add `-mcmodel=medium` and link with `--no-relax` (`optfile_append`)
  for tapes over 2 GB (w_exf at 100 steps: 9.5 GB of static storage).
  Driven by `harness/taf_runs.sh`, for a user with a TAF licence.

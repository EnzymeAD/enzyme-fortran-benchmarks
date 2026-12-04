! REQUIRES: fortran, flangenzyme_lld, fiats, fiats-main, fiats-model
! RUN: cd %fiats && ENZYME_LLD_PLUGIN=%lldEnzymePlugin FPM_LDFLAGS="-fuse-ld=lld -Wl,--load-pass-plugin=%lldEnzymePlugin" %fpm run --example concurrent-inferences --compiler flang --flag "-O3 -flto" -- --network %modelJson --trials 3 --do-concurrent | FileCheck %s
! RUN: cd %fiatsMain && %fpm run --example concurrent-inferences --compiler flang --flag "-O3" -- --network %modelJson --trials 3 --do-concurrent | FileCheck %s

! E3SM aerosol surrogate model (model.json from
! https://ucar-sea.github.io/SEA-ISS-2025-Cloud-microphysics-training/notebooks/paper-notebook.html).
! Times 263*15*317 concurrent inferences (example/concurrent-inferences.f90).
! The model.json is downloaded at configure time (BENCH_FIATS_MODEL, unless
! FIATS_MODEL_JSON points at an existing file); without it the test is skipped.

! CHECK: variable          mean           stdev
! CHECK: t_dc
! CHECK: Table row:
! CHECK: Surrogate & {{.*}} \

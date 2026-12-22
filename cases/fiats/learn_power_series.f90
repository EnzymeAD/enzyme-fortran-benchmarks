! REQUIRES: fortran, flangenzyme_lld, fiats, fiats-main
! RUN: cd %fiats && FPM_LDFLAGS="%flangEnzymeConfig -flto=thin" %fpm run --example learn-power-series --compiler flang --flag "-O3 -flto=thin%flangEnzymeConfig" -- --output-file %t.enzyme.json --repetitions 5 --epochs 10000 | FileCheck %s
! RUN: cd %fiatsMain && %fpm run --example learn-power-series --compiler flang --flag "-O3" -- --output-file %t.reference.json --repetitions 5 --epochs 10000 | FileCheck %s
! RUN: python3 %S/compare_models.py --rtol 1e-3 --atol 1e-4 %t.reference.json %t.enzyme.json

! Fiats training benchmark (example/learn-power-series.F90): trains a
! [8,196,196,196,196,6] ReLU network on 10 input/output pairs for 10000 epochs by default (the RUN lines pass --epochs 100 to keep the test fast).
! Same Enzyme-backprop-vs-manual comparison as learn_addition.f90 (run in the
! fiats-enzyme submodule %fiats with Enzyme, in the fiats-main submodule
! %fiatsMain with hand-coded back-propagation); the flags are passed
! explicitly rather than via the enzyme-lto profile so the RUN line works
! unchanged on both branches. The example times its training in-code
! (system_clock around repeated train() calls, like the SUNDIALS benchmarks)
! and reports median/minimum wall time for --repetitions runs, plus a LaTeX
! "Table row" that is also appended to the optional --table-file. Note the
! example also writes initial-network.json into the fiats directory.

! CHECK: Final cost:
! CHECK: repetitions: 5
! CHECK: training median wall time (s):
! CHECK: training minimum wall time (s):
! CHECK: Table row:
! CHECK: Power series & {{.*}} \

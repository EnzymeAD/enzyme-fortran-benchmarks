! REQUIRES: fortran, flangenzyme_lld, fiats, fiats-main
! RUN: cd %fiats && FPM_LDFLAGS="%flangEnzymeConfig -flto=thin" %fpm run --example learn-saturated-mixing-ratio --compiler flang --flag "-O3 -flto=thin%flangEnzymeConfig" -- --output-file %t.enzyme.json --repetitions 5 --epochs 10000 | FileCheck %s
! RUN: cd %fiatsMain && %fpm run --example learn-saturated-mixing-ratio --compiler flang --flag "-O3" -- --output-file %t.reference.json --repetitions 5 --epochs 10000 | FileCheck %s
! RUN: python3 %S/compare_models.py --rtol 1e-3 --atol 1e-4 %t.reference.json %t.enzyme.json

! Fiats surrogate-training benchmark (example/learn-saturated-mixing-ratio.F90):
! trains a [2,4,72,2,1] ReLU network on the ICAR SB04 saturated-mixing-ratio
! function (the train-cloud-microphysics proxy of
! https://ucar-sea.github.io/SEA-ISS-2025-Cloud-microphysics-training/notebooks/paper-notebook.html)
! for 10000 epochs by default (the RUN lines pass --epochs 100 to keep the test
! fast). This case replaces the former concurrent-inferences
! "Surrogate" row: inference never uses back-propagation, so only a training
! example exercises Enzyme. The example trains for a fixed number of epochs (no
! convergence tolerance or stop file) so the run time is bounded. On the
! enzyme-backprop branch of fiats (the
! fiats-enzyme submodule, %fiats) the per-pair gradient is computed by Enzyme
! at link time (the Flang Enzyme config passed via FPM_LDFLAGS, -flto=thin via --flag); on fiats
! main (the fiats-main submodule, %fiatsMain) the same example runs the
! hand-coded back-propagation, giving the baseline. The flags are passed
! explicitly instead of via the enzyme-lto profile so the same command works
! on both branches. The example times its training in-code (system_clock
! around repeated train() calls, like the SUNDIALS benchmarks) and reports
! median/minimum wall time for --repetitions runs, plus a LaTeX "Table row"
! that is also appended to the optional --table-file. Note the example also
! writes initial-network.json and cost.plt into the fiats directory.

! CHECK: Final cost:
! CHECK: repetitions: 5
! CHECK: training median wall time (s):
! CHECK: training minimum wall time (s):
! CHECK: Table row:
! CHECK: Surrogate & {{.*}} \

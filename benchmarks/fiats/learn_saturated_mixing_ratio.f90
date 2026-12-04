! REQUIRES: fortran, flangenzyme_lld, fiats, fiats-main
! RUN: cd %fiats && ENZYME_LLD_PLUGIN=%lldEnzymePlugin FPM_LDFLAGS="-fuse-ld=lld -Wl,--load-pass-plugin=%lldEnzymePlugin" %fpm run --example learn-saturated-mixing-ratio --compiler flang --flag "-O3 -flto" -- --output-file %t.network.json --repetitions 3 | FileCheck %s
! RUN: cd %fiatsMain && %fpm run --example learn-saturated-mixing-ratio --compiler flang --flag "-O3" -- --output-file %t.network.json --repetitions 3 | FileCheck %s

! Fiats surrogate-training benchmark (example/learn-saturated-mixing-ratio.F90):
! trains a [2,4,72,2,1] ReLU network on the ICAR SB04 saturated-mixing-ratio
! function (the train-cloud-microphysics proxy of
! https://ucar-sea.github.io/SEA-ISS-2025-Cloud-microphysics-training/notebooks/paper-notebook.html)
! for 10000 epochs. This case replaces the former concurrent-inferences
! "Surrogate" row: inference never uses back-propagation, so only a training
! example exercises Enzyme. The example trains for a fixed 10000 epochs (no
! convergence tolerance or stop file) so the run time is bounded. On the
! enzyme-backprop branch of fiats (the
! fiats-enzyme submodule, %fiats) the per-pair gradient is computed by Enzyme
! at link time (LLDEnzyme loaded via FPM_LDFLAGS, -flto via --flag); on fiats
! main (the fiats-main submodule, %fiatsMain) the same example runs the
! hand-coded back-propagation, giving the baseline. The flags are passed
! explicitly instead of via the enzyme-lto profile so the same command works
! on both branches. The example times its training in-code (system_clock
! around repeated train() calls, like the SUNDIALS benchmarks) and reports
! average/minimum wall time for --repetitions runs, plus a LaTeX "Table row"
! that is also appended to the optional --table-file. Note the example also
! writes initial-network.json and cost.plt into the fiats directory.

! CHECK: Epoch | Cost Function| System_Clock | Nodes per Layer
! CHECK: repetitions: 3
! CHECK: training average wall time (s):
! CHECK: training minimum wall time (s):
! CHECK: Table row:
! CHECK: Surrogate & {{.*}} \

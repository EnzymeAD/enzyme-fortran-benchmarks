! REQUIRES: fortran, flangenzyme_lld, fiats, fiats-main
! RUN: cd %fiats && ENZYME_LLD_PLUGIN=%lldEnzymePlugin FPM_LDFLAGS="-fuse-ld=lld -Wl,--load-pass-plugin=%lldEnzymePlugin" %fpm run --example learn-addition --compiler flang --flag "-O1 -flto" -- --output-file %t.network.json --repetitions 3 | FileCheck %s
! RUN: cd %fiatsMain && %fpm run --example learn-addition --compiler flang --flag "-O1" -- --output-file %t.network.json --repetitions 3 | FileCheck %s

! Fiats training benchmark (example/learn-addition.F90): trains a
! [8,64,64,64,6] ReLU network on 10 input/output pairs for 200000 epochs.
! On the enzyme-backprop branch of fiats (the fiats-enzyme submodule, %fiats)
! the per-pair gradient is computed by Enzyme at link time (LLDEnzyme loaded
! via FPM_LDFLAGS, -flto via --flag); on fiats main (the fiats-main submodule,
! %fiatsMain) the same example runs the hand-coded back-propagation, giving
! the baseline. The flags are passed explicitly instead of via the
! enzyme-lto profile so that the same command works on both branches. The
! example times its training in-code (system_clock around repeated train()
! calls, like the SUNDIALS benchmarks) and reports average/minimum wall time
! for --repetitions runs, plus a LaTeX "Table row" that is also appended to
! the optional --table-file. Note the example also writes initial-network.json
! into the fiats directory.

! CHECK: Cost
! CHECK: repetitions: 3
! CHECK: training average wall time (s):
! CHECK: training minimum wall time (s):
! CHECK: Table row:
! CHECK: Addition & {{.*}} \

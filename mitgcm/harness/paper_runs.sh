#!/bin/bash
# The runs behind the MITgcm numbers of the paper, at the pins of
# toolchain/toolchain.lock. Two phases, run from the harness checkout on the
# cluster's login node:
#
#   harness/paper_runs.sh check   builds and gradient checks of every variant
#   harness/paper_runs.sh time    timed runs, for the variants whose gradient
#                               check passed (results/EXP/VARIANT/gate.json)
#
# What each number needs:
#   - overhead tables (bench section, Tables "tapenade" and "mitgcm"): forward,
#     Tapenade with binomial checkpointing and Enzyme with the checkpointed
#     time loop, at the step count of the table row;
#   - the global_ocean.cs32x15 scaling figure: all five variants at 5 to 360
#     steps;
#   - Enzyme's memory per step against Tapenade without per-call
#     checkpointing (tapnock): the two experiments where tapnock's gradient
#     is right, plain Enzyme and tapnock, at several step counts.

set -euo pipefail
cd "$(dirname "$0")/.."
. toolchain/env.sh >/dev/null

# experiment and the step count of its table row
ROWS="
tutorial_tracer_adjsens 64
tutorial_global_oce_optim 80
global_ocean.90x40x15 80
bottom_ctrl_5x5 800
1D_ocean_ice_column 80
global_oce_latlon 64
global_oce_latlon.w_exf 100
obcs_ctrl 64
hs94.1x64x5 80
global_oce_biogeo_bling 32
lab_sea 64
global_ocean.cs32x15 360
offline_exf_seaice 480
isomip 40
tutorial_global_oce_biogeo 60
tutorial_dic_adjoffline 20
halfpipe_streamice 24
"
# experiments with a Tapenade set-up
TAP="tutorial_tracer_adjsens global_oce_latlon global_oce_latlon.w_exf
global_oce_biogeo_bling lab_sea global_ocean.cs32x15 isomip
tutorial_global_oce_biogeo halfpipe_streamice"
CS32_STEPS="5 10 20 45 90 180 360"
# tapnock against plain Enzyme
NOCK="lab_sea:4 8 16 32 64;global_oce_latlon.w_exf:5 10 20 50 100"

has_tap() { case " $(echo $TAP) " in *" $1 "*) return 0;; esac; return 1; }

# the variants of each experiment: "VARIANT[:STEPS ...]"
plan() {
  echo "$ROWS" | while read -r exp steps; do
    test -n "$exp" || continue
    if test "$exp" = global_ocean.cs32x15; then
      for v in fwd-flang tap-flang tapbin-flang enz-flang enzckpt-flang; do
        echo "$exp $v $CS32_STEPS"
      done
      continue
    fi
    echo "$exp fwd-flang $steps"
    echo "$exp enzckpt-flang $steps"
    if has_tap "$exp"; then echo "$exp tapbin-flang $steps"; fi
  done
  echo "$NOCK" | tr ';' '\n' | while IFS=: read -r exp steps; do
    echo "$exp tapnock-flang $steps"
    echo "$exp enz-flang $steps"
  done
}

case "${1:-}" in
  list)
    plan ;;
  check)
    # forward variants have no gradient check: build them only
    plan | while read -r exp v steps; do
      if test "${v%%-*}" = fwd; then harness/submit.py build "$exp" "$v"
      else harness/submit.py gate "$exp" "$v"; fi
    done ;;
  time)
    plan | while read -r exp v steps; do
      # ONLY=<regex> limits the submission to the variants it matches
      if test -n "${ONLY:-}" && ! echo "$v" | grep -Eq "$ONLY"; then continue; fi
      if test "${v%%-*}" != fwd; then
        g=$BENCH_ROOT/results/$exp/$v/gate.json
        # passed, at the pinned MITgcm and LLVM, and for Enzyme at the pinned Enzyme
        ok=$(python3 -c "
import json, sys
r = json.load(open(sys.argv[1])); p = r['provenance']
print(r['ok'] and (p['mitgcm_rev'] in sys.argv[2].split() or (p['mitgcm_rev'] in sys.argv[5].split()
                                                     and not r['variant'].startswith('enzckpt')))
      and p['llvm_ref'] == sys.argv[3]
      and (not r['variant'].startswith('enz') or p['enzyme_ref'] == sys.argv[4]))" \
             "$g" "$MITGCM_REF ${MITGCM_EQUIV_REFS:-}" "$LLVM_REF" "$ENZYME_REF" "${MITGCM_NOCKPT_EQUIV_REFS:-}" 2>/dev/null || echo False)
        if test "$ok" != True; then echo "skip $exp $v: no passing gradient check at the pins"; continue; fi
      fi
      harness/submit.py run "$exp" "$v" --steps $steps
    done ;;
  *)
    sed -n '2,17p' "$0"; exit 2 ;;
esac

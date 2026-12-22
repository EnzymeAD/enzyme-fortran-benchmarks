#!/bin/bash
# TAF numbers for the comparison with MITgcm-AD v2 (Table 3 of that paper:
# global_with_exf, global_ocean.cs32x15, global_oce_biogeo), for a user with
# a TAF licence (staf in PATH; the builds run staf on the compute nodes,
# which must reach the TAF server). It can use the toolchain and the pinned
# MITgcm tree of another user (BENCH_SHARED_ROOT, read only) and writes
# everything to BENCH_ROOT. The TAF-generated code stays in BENCH_ROOT/work.
#
# Run from the login node, one phase at a time; each phase submits Slurm
# jobs (one exclusive node each) and returns. "status" shows how far it got.
#
#   harness/taf_runs.sh preflight  checks staf, paths and the Slurm account
#                                (on a compute node)
#   harness/taf_runs.sh smoke      build and gradient check of global_with_exf
#                                (about 10 minutes)
#   harness/taf_runs.sh check      build and gradient check of all three
#   harness/taf_runs.sh time       timed runs (5 + 1 warm-up) at the step
#                                counts of the paper, for the builds whose
#                                gradient check passed; the forward model too
#   harness/taf_runs.sh status     results so far; writes BENCH_ROOT/taf-report.tar.gz
#                                (all records and logs, no generated code)
#
# Variant: tafmem-flang keeps every time step in memory (tamc.h nchklev_1 =
# the steps of the run, outer levels 1), as MITgcm-AD v2 tuned TAF.
#
# Environment:
#   BENCH_ROOT          where the builds and results go
#   BENCH_SHARED_ROOT   the BENCH_ROOT of a user whose toolchain installs,
#                       MITgcm tree and Tapenade gradient checks to use
#                       (default: BENCH_ROOT)
#   CS32_NCHKLEV_2=N    split the 360 steps of cs32x15 into N segments
#                       (two-level checkpointing) if all 360 steps do not fit
#                       in memory (the paper's nodes have 62 GB; N=8 there);
#                       run smoke/check/time again after setting it

set -euo pipefail
: "${BENCH_ROOT:?set BENCH_ROOT}"
SHARED=${BENCH_SHARED_ROOT:-$BENCH_ROOT}
HARNESS=$(cd "$(dirname "$0")/.." && pwd)
export BENCH_ROOT
export BENCH_INSTALL=${BENCH_INSTALL:-$SHARED/install}
export BENCH_MITGCM_ROOT=${BENCH_MITGCM_ROOT:-$SHARED/src/MITgcm}
# group-writable results, for a BENCH_ROOT shared with another user
umask 002
mkdir -p "$BENCH_ROOT/logs" "$BENCH_ROOT/results" "$BENCH_ROOT/work"
cd "$HARNESS"
. toolchain/env.sh >/dev/null

FWD=fwd-flang
VARIANTS="tafmem-flang"
# experiment and the steps of the paper's table
ROWS="
global_oce_latlon.w_exf 100
global_ocean.cs32x15 360
tutorial_global_oce_biogeo 60
"
# the steps tafmem holds in memory: the steps of the run, divided over
# nchklev_2 segments for cs32x15 if CS32_NCHKLEV_2 is set
levels() {  # EXPERIMENT STEPS
  local n2=1
  if test "$1" = global_ocean.cs32x15; then n2=${CS32_NCHKLEV_2:-1}; fi
  echo "TAF_NCHKLEV_1=$(( ($2 + n2 - 1) / n2 )) TAF_NCHKLEV_2=$n2"
}

submit_gates() {  # EXPERIMENT...
  for exp in "$@"; do
    steps=$(echo "$ROWS" | awk -v e="$exp" '$1 == e { print $2 }')
    for v in $VARIANTS; do
      # a build that succeeded at the same tamc.h levels is kept: only its
      # gradient check runs again (no second TAF run)
      if test "$(build_ok "$exp" "$v" $(levels "$exp" "$steps"))" = True; then
        echo "$exp $v: built, gradient check only"
        harness/submit.py check "$exp" "$v"
      else
        env $(levels "$exp" "$steps") harness/submit.py gate "$exp" "$v"
      fi
    done
  done
}

build_ok() {  # EXPERIMENT VARIANT TAF_NCHKLEV_1=N TAF_NCHKLEV_2=M
  python3 -c "
import json, sys
try:
    b = json.load(open(sys.argv[1]))
    o = b.get('overlay') or {}
    want = dict(a.split('=') for a in sys.argv[2:])
    print(b['ok'] and (not o.get('name') or (o.get('nchklev_1') == int(want['TAF_NCHKLEV_1'])
                                             and o.get('nchklev_2') == int(want['TAF_NCHKLEV_2']))))
except Exception:
    print(False)" "$BENCH_ROOT/work/$1/$2/build.json" "${@:3}"
}

gate_ok() {  # EXPERIMENT VARIANT
  python3 -c "
import json, sys
try: print(json.load(open(sys.argv[1]))['ok'])
except Exception: print(False)" "$BENCH_ROOT/results/$1/$2/gate.json"
}

case "${1:-}" in
  preflight)
    echo "BENCH_ROOT=$BENCH_ROOT"
    for d in "$LLVM_PREFIX/bin/flang" "$MITGCM_ROOT/tools/genmake2" "$BENCH_ROOT/logs"; do
      test -e "$d" || { echo "missing $d"; exit 1; }
    done
    test -w "$BENCH_ROOT/results" || { echo "cannot write $BENCH_ROOT/results"; exit 1; }
    echo "MITgcm $(git -c safe.directory='*' -C "$MITGCM_ROOT" rev-parse --short HEAD) (pin ${MITGCM_REF:0:9})"
    command -v staf >/dev/null || { echo "staf is not in PATH on the login node"; exit 1; }
    echo "login node: staf is $(command -v staf)"
    # the build runs staf on a compute node: same PATH, and the TAF server
    # must be reachable from there
    srun -N1 -t 5 --export=ALL bash -c '
      echo "compute node $(hostname): staf is $(command -v staf || echo MISSING)"
      timeout 10 curl -sS -o /dev/null -w "fastopt.de http %{http_code}\n" http://fastopt.de/ || echo "fastopt.de: no http"'
    ;;
  smoke)
    submit_gates global_oce_latlon.w_exf ;;
  check)
    submit_gates $(echo "$ROWS" | awk 'NF { print $1 }') ;;
  time)
    echo "$ROWS" | while read -r exp steps; do
      test -n "$exp" || continue
      harness/submit.py all "$exp" "$FWD" --steps "$steps"
      for v in $VARIANTS; do
        if test "$(gate_ok "$exp" "$v")" != True; then
          echo "skip $exp $v: no passing gradient check (harness/taf_runs.sh check)"; continue
        fi
        harness/submit.py run "$exp" "$v" --steps "$steps"
      done
    done ;;
  status)
    squeue -u "$USER" -h -o "%.10i %.40j %.8T %.10M" || true
    python3 - "$BENCH_ROOT" "$SHARED" "$ROWS" <<'EOF'
import json, statistics, sys
from pathlib import Path
root, owner, rows = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3].split()
def load(p):
    try:
        return json.loads(p.read_text())
    except Exception:
        return None
for exp, steps in zip(rows[::2], rows[1::2]):
    print(exp)
    ref = load(owner / "results" / exp / "tapbin-flang" / "gate.json")
    names = {d.name for top in ("work", "results") for d in (root / top / exp).glob("*")}
    for v in sorted(names):
        vdir = root / "results" / exp / v
        b = load(root / "work" / exp / v / "build.json")
        line = "  %-16s" % v
        if b:
            line += " build %s" % ("ok" if b["ok"] else "FAILED (see work/%s/%s/build/*.log)" % (exp, v))
            if b.get("ad_tool_s"):
                line += " (staf %.0f s)" % sum(b["ad_tool_s"].values())
        g = load(vdir / "gate.json")
        if g:
            worst = max((abs(p["one_minus_ratio"]) for p in g["grdchk"]), default=None)
            line += "; gradient check %s, max |1-FD/adj| %s" % (
                "ok" if g["ok"] else "FAILED", "%.1e" % worst if worst is not None else "-")
            if ref and g.get("fc") and ref.get("fc") and g["steps"] == ref["steps"]:
                line += ", fc rel. diff to Tapenade %.1e" % (abs(g["fc"] - ref["fc"]) / abs(ref["fc"]))
        runs = [load(f) for f in sorted(vdir.glob("s%s-r*.json" % steps))]
        runs = [r for r in runs if r and r.get("ok")]
        if runs:
            wall = statistics.median(r["measure"]["wall_s"] for r in runs)
            rss = max(r["measure"]["maxrss_kb"] for r in runs) / 2 ** 20
            line += "; %s steps: %d runs, median %.2f s, peak RSS %.1f GiB" % (steps, len(runs), wall, rss)
        print(line)
EOF
    tar -czf "$BENCH_ROOT/taf-report.tar.gz" -C "$BENCH_ROOT" results logs \
      $(cd "$BENCH_ROOT" && ls work/*/*/build.json work/*/*/build/*.log work/*/*/overlay/tamc.h 2>/dev/null) 2>/dev/null || true
    echo "report: $BENCH_ROOT/taf-report.tar.gz"
    ;;
  *)
    sed -n '2,35p' "$0"; exit 2 ;;
esac

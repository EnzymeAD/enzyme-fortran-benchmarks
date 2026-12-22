#!/usr/bin/env python3
"""Correctness gate: compare the gradient checks of the gate runs.

Usage: verify.py EXPERIMENT [VARIANT ...] [--tol 1e-6]

Reads $BENCH_ROOT/results/EXPERIMENT/VARIANT/gate.json (harness/run.py --gate).
The first variant is the reference (default: all adjoint variants that have a
gate run; reference is the first in alphabetical order). The cost function
and each adjoint gradient of the other variants must agree with the
reference to the relative tolerance. Each adjoint gradient is also shown
against the finite-difference value of the same run.
Exit status 0 if all agree.
"""

import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common


def rel(a, b):
    scale = max(abs(a), abs(b))
    return abs(a - b) / scale if scale > 0 else 0.0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("experiment")
    ap.add_argument("variants", nargs="*")
    ap.add_argument("--tol", type=float, default=1e-6)
    args = ap.parse_args()

    paths = common.env_paths()
    cfg = common.load_config()
    variants = args.variants or sorted(
        v for v, c in cfg["variants"].items() if c["kind"] != "fwd"
        and (common.result_dir(paths, args.experiment, v) / "gate.json").exists())
    if len(variants) < 1:
        raise SystemExit("no gate runs for %s" % args.experiment)

    runs = {}
    for v in variants:
        path = common.result_dir(paths, args.experiment, v) / "gate.json"
        with open(path) as f:
            runs[v] = json.load(f)

    bad = False
    ref = variants[0]
    for v in variants:
        r = runs[v]
        if not r["ok"] or not r["grdchk"]:
            print("%-14s FAILED: run not ok or no gradient check lines" % v)
            bad = True
            continue
        print("%-14s fc = %.15e" % (v, r["fc"]))
        for g in r["grdchk"]:
            print("  point %d: adjoint %.13e  finite diff. %.13e  (rel. %.1e)" % (
                g["id"], g["adj"], g["fd"], rel(g["adj"], g["fd"])))
        if v == ref:
            continue
        diffs = [rel(r["fc"], runs[ref]["fc"])]
        if len(r["grdchk"]) != len(runs[ref]["grdchk"]):
            print("  different number of gradient check points than %s" % ref)
            bad = True
            continue
        diffs += [rel(a["adj"], b["adj"]) for a, b in zip(r["grdchk"], runs[ref]["grdchk"])]
        worst = max(diffs)
        verdict = "agrees with" if worst <= args.tol else "DIFFERS from"
        print("  %s %s: largest relative difference %.1e (tolerance %.0e)" % (
            verdict, ref, worst, args.tol))
        bad = bad or worst > args.tol

    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Collect the timed results into one CSV file (one row per run).

Usage: collect.py [OUTPUT.csv]     (default: $BENCH_ROOT/results/runs.csv)
"""

import csv
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common

FIELDS = ["experiment", "variant", "kind", "compiler", "steps", "label", "warmup", "ok",
          "wall_s", "user_s", "sys_s", "main_loop_wall_s", "all_wall_s", "maxrss_kb",
          "tape_peak_bytes", "run_dir_bytes", "signal", "returncode", "fc", "host",
          "cpu_model", "slurm_job_id", "mitgcm_rev", "llvm_ref", "enzyme_ref",
          "tapenade_version", "config_sha"]


def timer(timers, prefix):
    for name, val in timers.items():
        if name.startswith(prefix):
            return val["wall_s"]
    return None


def main():
    paths = common.env_paths()
    root = paths["BENCH_ROOT"] / "results"
    out = sys.argv[1] if len(sys.argv) > 1 else str(root / "runs.csv")
    rows = []
    for path in sorted(root.glob("*/*/s*-*.json")):
        with open(path) as f:
            r = json.load(f)
        row = {k: r.get(k) for k in FIELDS}
        row.update({k: r["measure"].get(k) for k in
                    ("wall_s", "user_s", "sys_s", "maxrss_kb", "tape_peak_bytes", "signal",
                     "returncode")})
        row["main_loop_wall_s"] = timer(r["timers"], "THE_MAIN_LOOP")
        row["all_wall_s"] = timer(r["timers"], "ALL ")
        row.update({k: r["node"].get(k) for k in ("host", "cpu_model", "slurm_job_id")})
        row.update({k: r["provenance"].get(k) for k in
                    ("mitgcm_rev", "llvm_ref", "enzyme_ref", "tapenade_version", "config_sha")})
        rows.append(row)
    with open(out, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=FIELDS)
        w.writeheader()
        w.writerows(rows)
    print("%d runs -> %s" % (len(rows), out))


if __name__ == "__main__":
    main()

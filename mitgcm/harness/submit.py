#!/usr/bin/env python3
"""Submit harness steps as Slurm jobs (one exclusive node each).

Usage:
  submit.py build EXPERIMENT VARIANT|@SET [...]
  submit.py gate  EXPERIMENT VARIANT [...]      build, then the gate run
  submit.py check EXPERIMENT VARIANT [...]      the gate run of the existing build
  submit.py run   EXPERIMENT VARIANT [...] --steps N [N ...] | --sweep | --paper
  submit.py all   EXPERIMENT VARIANT [...] --steps ... | --sweep | --paper
                                                 build, gate run, timed runs

Several variants can be given; each gets its own job chain. @SET stands for
the variants of variant_sets[SET] in config.json (e.g. @paper); a variant the
experiment cannot build is skipped with the reason. Timed runs wait
for the build of the same variant (afterok). Options after "--" go to sbatch
(for example: -- --nodelist=NODE).
"""

import argparse
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common


def sbatch(name, args, after=None, extra=()):
    cmd = ["sbatch", "--parsable", "--export=ALL", "--job-name=" + name,
           "--output=%s/logs/%%x-%%j.out" % os.environ["BENCH_ROOT"],
           # a job whose build failed leaves the queue instead of waiting forever
           "--kill-on-invalid-dep=yes"]
    if after:
        cmd.append("--dependency=afterok:" + ":".join(after))
    cmd += list(extra)
    cmd.append(str(common.REPO / "harness" / "slurm" / "job.sbatch"))
    cmd += args
    env = dict(os.environ, BENCH_REPO_DIR=str(common.REPO))
    job = subprocess.run(cmd, env=env, check=True, capture_output=True, text=True).stdout.strip()
    print("%s  %s" % (job, name))
    return job


def main():
    argv = sys.argv[1:]
    extra = []
    if "--" in argv:
        i = argv.index("--")
        argv, extra = argv[:i], argv[i + 1:]
    ap = argparse.ArgumentParser()
    ap.add_argument("action", choices=["build", "gate", "check", "run", "all"])
    ap.add_argument("experiment")
    ap.add_argument("variants", nargs="+")
    ap.add_argument("--steps", type=int, nargs="+")
    ap.add_argument("--sweep", action="store_true", help="the experiment's sweep of step counts")
    ap.add_argument("--paper", action="store_true", help="the step count of MITgcm-AD v2")
    ap.add_argument("--reps", type=int)
    args = ap.parse_args(argv)

    paths = common.env_paths()
    cfg = common.load_config()
    steps = list(args.steps or [])
    variants = []
    for variant in common.expand_variants(cfg, args.variants):
        exp_cfg, var_cfg = common.lookup(cfg, args.experiment, variant)
        reason = common.unsupported(paths, exp_cfg, var_cfg)
        if reason:
            print("skip %s %s: %s" % (args.experiment, variant, reason))
        elif variant not in variants:
            variants.append(variant)
    exp_cfg = cfg["experiments"][args.experiment]
    if args.sweep:
        steps += exp_cfg["sweep"]
    if args.paper:
        if not exp_cfg["paper_steps"]:
            raise SystemExit("%s is not in the paper" % args.experiment)
        steps.append(exp_cfg["paper_steps"])
    if args.action in ("run", "all") and not steps:
        raise SystemExit("give --steps, --sweep or --paper")

    for variant in variants:
        ident = "%s.%s" % (args.experiment, variant)
        after = None
        if args.action in ("build", "gate", "all"):
            after = [sbatch("build." + ident, ["build.py", args.experiment, variant], extra=extra)]
        # a forward build has no gradient to check
        if args.action in ("gate", "check", "all") and cfg["variants"][variant]["kind"] != "fwd":
            sbatch("gate." + ident, ["run.py", args.experiment, variant, "--gate"],
                   after=after, extra=extra)
        if args.action in ("run", "all"):
            for n in sorted(set(steps)):
                cmd = ["run.py", args.experiment, variant, "--steps", str(n)]
                if args.reps is not None:
                    cmd += ["--reps", str(args.reps)]
                sbatch("run%d.%s" % (n, ident), cmd, after=after, extra=extra)


if __name__ == "__main__":
    main()

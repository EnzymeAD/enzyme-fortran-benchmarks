#!/usr/bin/env python3
"""Run one (experiment, variant) executable and record time and memory.

Usage:
  run.py EXPERIMENT VARIANT --gate
  run.py EXPERIMENT VARIANT --steps N [--reps R] [--warmups W] [--keep]

--gate   One run of the set-up as shipped (gradient check on). The output is
         kept for harness/verify.py. Not a timing.
--steps  Timed runs with N time steps and the gradient check off, so that
         an adjoint run is one forward and one reverse sweep.

Run directories are prepared as siblings of the input directories in the
MITgcm tree (the prepare_run scripts use relative paths, also into other
experiments), then copied with every link resolved to a directory under
defaults.run_root (/dev/shm, a RAM disk: the nodes have no local disk) and
run there, so that no run reads or writes the shared file system while it
is timed. Results go to
$BENCH_ROOT/results/EXPERIMENT/VARIANT/. Run inside a Slurm job
(harness/submit.py run ...).
"""

import argparse
import csv
import os
import re
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common
import measure

TAPE_PATTERNS = {"tap": ["tapStack*"], "tapbin": ["tapStack*"], "tapnock": ["tapStack*"], "taf": ["tapelev*"], "enz": [],
                 "enzckpt": [], "fwd": []}


def prepare_run_dir(run_dir, exp_root, input_dirs, exe):
    """Link the input files as verification/testreport does (linkdata)."""
    if run_dir.exists():
        shutil.rmtree(run_dir)
    run_dir.mkdir()
    for name in input_dirs:
        src = exp_root / name
        if not src.is_dir():
            raise SystemExit("no input directory %s" % src)
        for item in sorted(src.iterdir()):
            dst = run_dir / item.name
            if item.is_dir() or dst.exists() or dst.is_symlink():
                continue
            dst.symlink_to(os.path.join("..", name, item.name))
    if os.access(run_dir / "prepare_run", os.X_OK):
        subprocess.run(["./prepare_run"], cwd=run_dir, check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)
    (run_dir / exe.name).symlink_to(exe)


def patch_namelist(run_dir, filename, values):
    """Set KEY=VALUE in a namelist file of the run directory. The file is
    usually a link into the MITgcm tree: replace the link with a changed copy.
    A key written GROUP:KEY is added to the namelist group if no line sets it."""
    path = run_dir / filename
    text = path.read_text()
    for key, value in values.items():
        group, _, key = key.rpartition(":")
        line = " %s=%s," % (key, value)
        pat = re.compile(r"^[ \t]*%s[ \t]*=.*$" % re.escape(key), re.I | re.M)
        if pat.search(text):
            text = pat.sub(line, text)
            continue
        head = re.compile(r"^[ \t]*&%s[ \t]*$" % re.escape(group), re.I | re.M)
        if not group or not head.search(text):
            raise SystemExit("%s: no line sets %s" % (path, key))
        text = head.sub(lambda m: m.group(0) + "\n" + line, text, count=1)
    if path.is_symlink():
        path.unlink()
    path.write_text(text)


def steps_patch(steps_cfg, steps):
    if steps_cfg["key"].lower() == "ntimesteps":
        return {steps_cfg["key"]: str(steps)}
    return {steps_cfg["key"]: "%.1f" % (steps * steps_cfg["seconds_per_step"])}


def fnum(text):
    return float(text.replace("D", "E").replace("d", "e"))


def parse_output(run_dir):
    """MITgcm's own timers, the cost function and the gradient check lines."""
    text = ""
    for name in ("STDOUT.0000", "output.txt"):
        path = run_dir / name
        if path.exists():
            text += path.read_text(errors="replace")
    timers = {}
    for m in re.finditer(r'Seconds in section "([^"]+)":\s*\n.*?User time:\s*(\S+)\s*\n'
                         r'.*?System time:\s*(\S+)\s*\n.*?Wall clock time:\s*(\S+)', text):
        name = re.sub(r"\s+", " ", m.group(1)).strip()
        timers.setdefault(name, {"user_s": fnum(m.group(2)), "sys_s": fnum(m.group(3)),
                                 "wall_s": fnum(m.group(4))})
    fc = [fnum(v) for v in re.findall(r"global fc =\s*(\S+)", text)]
    grdchk = []
    for m in re.finditer(r"grdchk output \(g\):\s*(\d+)\s+(\S+)\s+(\S+)\s+(\S+)", text):
        grdchk.append({"id": int(m.group(1)), "fd": fnum(m.group(2)),
                       "adj": fnum(m.group(3)), "one_minus_ratio": fnum(m.group(4))})
    ended = "PROGRAM MAIN: Execution ended Normally" in text or "ended normally" in text.lower()
    # the checkpointed time loop's summary (pkg/enzyme/enzyme_ckpt.c, ENZYME_CKPT_VERBOSE=1)
    ckpt = None
    m = re.search(r"ENZYME_CKPT rule binomial snapshots=(\d+): regions=(\d+) bytes=(\d+) "
                  r"forward_steps=(\d+) taped_steps=(\d+) stores=(\d+) restores=(\d+)", text)
    if m:
        ckpt = dict(zip(("snapshots", "regions", "snapshot_bytes", "forward_steps",
                         "taped_steps", "stores", "restores"), map(int, m.groups())))
    return {"timers": timers, "fc": fc[0] if fc else None, "grdchk": grdchk,
            "ended_normally": ended, "ckpt": ckpt}


def stage(run_dir, root):
    """Copy the prepared run directory, links resolved, to a fresh directory
    under root; the copy is where the model runs."""
    root.mkdir(parents=True, exist_ok=True)
    dst = root / ("%s.%d" % (run_dir.name, os.getpid()))
    if dst.exists():
        shutil.rmtree(dst)
    shutil.copytree(run_dir, dst, symlinks=False)
    shutil.rmtree(run_dir)
    return dst


def dir_bytes(path):
    total = 0
    for root, _, files in os.walk(path):
        for name in files:
            full = os.path.join(root, name)
            if not os.path.islink(full):
                total += os.path.getsize(full)
    return total


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("experiment")
    ap.add_argument("variant")
    mode = ap.add_mutually_exclusive_group(required=True)
    mode.add_argument("--gate", action="store_true")
    mode.add_argument("--steps", type=int)
    ap.add_argument("--reps", type=int)
    ap.add_argument("--warmups", type=int)
    ap.add_argument("--keep", action="store_true", help="keep the run directories")
    args = ap.parse_args()

    paths = common.env_paths()
    cfg = common.load_config()
    exp_cfg, var_cfg = common.lookup(cfg, args.experiment, args.variant)
    dflt = cfg["defaults"]
    # run-time settings of the variant, e.g. ENZYME_CKPT_SNAPSHOTS
    run_env = {k: str(v) for k, v in var_cfg.get("run_env", {}).items()}
    if args.gate:
        # e.g. fewer snapshots, so that the checked gradient comes from a run
        # that recomputes steps
        run_env.update({k: str(v) for k, v in var_cfg.get("gate_env", {}).items()})
    reps = args.reps if args.reps is not None else dflt["repetitions"]
    warmups = args.warmups if args.warmups is not None else dflt["warmups"]

    work = common.work_dir(paths, args.experiment, args.variant)
    exe = work / "build" / var_cfg["exe"]
    if not exe.exists():
        raise SystemExit("no executable %s (run build.py first)" % exe)
    exp_root = paths["MITGCM_ROOT"] / "verification" / exp_cfg["dir"]
    input_dirs = exp_cfg["input"][common.setup_of(exp_cfg, var_cfg)]
    out_dir = common.result_dir(paths, args.experiment, args.variant)
    out_dir.mkdir(parents=True, exist_ok=True)

    if args.gate:
        plan = [("gate", False)]
        steps = exp_cfg["test_steps"]
    else:
        plan = [("w%d" % i, True) for i in range(warmups)] + [("r%d" % i, False) for i in range(reps)]
        steps = args.steps

    from pathlib import Path
    # per user: a run root left by another user cannot be removed
    run_root = Path(os.path.expandvars(os.environ.get("BENCH_RUN_ROOT") or dflt.get("run_root") or ""))
    if str(run_root) and run_root.exists():
        # left over by a run that did not finish; each job has its node to
        # itself (harness/submit.py), so nothing else uses it
        shutil.rmtree(run_root)

    # The run directories go next to the input directories of the experiment
    # (their links are relative, as testreport's). A user who cannot write to
    # the MITgcm tree gets a mirror of verification/ in BENCH_ROOT: links to
    # every experiment, and for this one a directory of links to its entries.
    run_parent = exp_root
    if not os.access(exp_root, os.W_OK):
        mirror = paths["BENCH_ROOT"] / "verification"
        mirror.mkdir(parents=True, exist_ok=True)
        for d in exp_root.parent.iterdir():
            m = mirror / d.name
            if d == exp_root:
                # a link made while another experiment ran is replaced by
                # a directory of links
                if m.is_symlink():
                    m.unlink()
                m.mkdir(exist_ok=True)
                for item in d.iterdir():
                    if not (m / item.name).is_symlink() and not (m / item.name).exists():
                        (m / item.name).symlink_to(item)
            elif not m.is_symlink() and not m.exists():
                m.symlink_to(d)
        run_parent = mirror / exp_root.name

    failed = False
    for label, warmup in plan:
        tag = "gate" if args.gate else "s%d-%s" % (steps, label)
        run_dir = run_parent / ("bench.%s.%s.%s" % (args.experiment, args.variant, tag))
        prepare_run_dir(run_dir, exp_root, input_dirs, exe)
        tree_dir = run_dir
        if str(run_root):
            run_dir = stage(run_dir, run_root)
        staged_bytes = dir_bytes(run_dir)
        patches = {}
        if not args.gate:
            for filename, values in dflt["timed_patches"].items():
                patches.setdefault(filename, {}).update(values)
            for filename, values in exp_cfg.get("timed_patches", {}).items():
                patches.setdefault(filename, {}).update(values)
            patches.setdefault(exp_cfg["steps"]["file"], {}).update(
                steps_patch(exp_cfg["steps"], steps))
        else:
            # Namelist changes a variant needs for its gradient check, by experiment.
            for filename, values in var_cfg.get("gate_patches", {}).get(args.experiment, {}).items():
                patches.setdefault(filename, {}).update(values)
        for filename, values in patches.items():
            patch_namelist(run_dir, filename, values)

        meas, samples = measure.run_measured(
            ["./" + exe.name], cwd=str(run_dir), stdout_path=str(run_dir / "output.txt"),
            cpu=dflt["cpu"], tape_patterns=TAPE_PATTERNS[var_cfg["kind"]],
            interval=dflt["sample_interval_s"], memory_limit_gb=dflt["run_memory_limit_gb"],
            env=run_env)
        parsed = parse_output(run_dir)
        ok = meas["returncode"] == 0 and parsed["ended_normally"]
        if args.gate:
            # the gradient check passes only if the adjoint agrees with the
            # finite differences at every check point
            tol = exp_cfg.get("fd_tolerance", dflt["fd_tolerance"])
            g = parsed["grdchk"]
            parsed["fd_tolerance"] = tol
            parsed["fd_ok"] = bool(g) and all(abs(p["one_minus_ratio"]) <= tol for p in g)
            ok = ok and parsed["fd_ok"]
        want = run_env.get("ENZYME_CKPT_SNAPSHOTS")
        if want is not None and parsed["ckpt"] is not None and \
                parsed["ckpt"]["snapshots"] != min(int(want), steps - 1):
            ok = False  # the rule did not use the snapshot count the variant sets
            parsed["ckpt_mismatch"] = True
        failed = failed or not ok

        record = {
            "experiment": args.experiment, "variant": args.variant, "kind": var_cfg["kind"],
            "compiler": var_cfg["compiler"], "mode": "gate" if args.gate else "timed",
            "steps": steps, "label": label, "warmup": warmup, "ok": ok, "patches": patches,
            "run_env": run_env,
            "measure": meas, "run_dir_bytes": dir_bytes(run_dir) - staged_bytes,
            "run_root": str(run_root) or None,
            "node": common.node_info(), "provenance": common.provenance(paths),
        }
        record.update(parsed)
        build_json = work / "build.json"
        if build_json.exists():
            record["build_json"] = str(build_json)
        common.write_json(out_dir / (tag + ".json"), record)
        with open(out_dir / (tag + ".timeline.csv"), "w", newline="") as f:
            w = csv.writer(f)
            w.writerow(["seconds", "rss_kb", "tape_bytes"])
            w.writerows(samples)
        # keep the text output of the gate run, of the first repetition and of failures
        if args.gate or label == "r0" or not ok:
            for name in ("output.txt", "STDOUT.0000", "STDERR.0000"):
                if (run_dir / name).exists():
                    shutil.copyfile(run_dir / name, out_dir / ("%s.%s" % (tag, name)))
        print("%s %s %s: %s wall %.2f s, peak RSS %.0f MB, tape on disk %.0f MB" % (
            args.experiment, args.variant, tag, "ok" if ok else "FAILED (%s)" % (
                meas["signal"] or meas["returncode"]),
            meas["wall_s"], meas["maxrss_kb"] / 1024, meas["tape_peak_bytes"] / 2 ** 20),
            flush=True)
        if args.keep and run_dir != tree_dir:
            shutil.move(str(run_dir), str(tree_dir))  # kept where it was prepared
        elif not args.keep:
            shutil.rmtree(run_dir)
        if not ok:
            break  # a failed size is recorded once, not repeated

    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()

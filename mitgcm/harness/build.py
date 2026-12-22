#!/usr/bin/env python3
"""Build one (experiment, variant) executable and record how it was built.

Usage: build.py EXPERIMENT VARIANT [--jobs N] [--keep]

The build tree is $BENCH_ROOT/work/EXPERIMENT/VARIANT/build. The record
(build.json: times, flags, compiler version, commits) is written next to it.
Run it inside a Slurm job (harness/submit.py build ...).
"""

import argparse
import os
import re
import shlex
import shutil
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common


def make_overlay(name, root, code, out):
    """Write the files of overlay NAME (overlays/NAME.py) for this code
    directory of the pinned MITgcm tree to OUT. Returns what it recorded."""
    mod = common.load_overlay(name)
    if hasattr(mod, "unsupported"):
        reason = mod.unsupported(root, code)
        if reason:
            raise SystemExit("overlay %s: %s" % (name, reason))
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    info = mod.make(root, code, out) or {}
    info["files"] = {f.name: common.file_sha(f) for f in sorted(out.iterdir())}
    return info


def build_script(paths, exp_cfg, var_cfg, comp_cfg, build, jobs, mem_limit_gb, overlay=None):
    root = paths["MITGCM_ROOT"]
    code = common.code_dir(paths, exp_cfg, var_cfg)
    lines = ["set -eo pipefail"]
    # The nodes have a tmpfs root and no Slurm memory limit: stop a full-LTO
    # Enzyme link before it takes the node down (limit per process, in kB).
    if mem_limit_gb:
        lines.append("ulimit -v %d" % (mem_limit_gb * 2 ** 20))
    for mod in comp_cfg["modules"]:
        lines.append("module load %s" % mod)
    for key, val in comp_cfg["env"].items():
        lines.append('export %s="%s"' % (key, val))
    # the flang optfile switches to an Enzyme LTO build when ENZYME_PREFIX is set
    if var_cfg.get("enzyme"):
        prefix = paths["ENZYME_PREFIX_BENCH"]
        if not (prefix / "lib").is_dir():
            raise SystemExit("no Enzyme install %s" % prefix)
        lines.append('export ENZYME_PREFIX="%s"' % prefix)
    else:
        lines.append("unset ENZYME_PREFIX")
    # the optfiles take the NetCDF of the compiler from NETCDF_ROOT
    if "netcdf" in exp_cfg.get("needs", []):
        lines.append('export NETCDF_ROOT="%s"'
                     % paths["NETCDF_PREFIX_" + var_cfg["compiler"].upper()])
    lines.append('export PATH="%s/bin:$PATH"' % paths["TAPENADE_HOME"])
    # time the source-transformation tools through shims that come first in PATH
    lines.append('export AD_TOOL_TIMES="%s"' % (build.parent / "ad_tool_times.txt"))
    lines.append('export PATH="%s:$PATH"' % (common.REPO / "harness" / "shims"))
    lines.append("cd %s" % shlex.quote(str(build)))
    # As testreport and tools/ci/run_enzyme_test.sh: an experiment whose
    # preprocessed source extends beyond column 72 says so in build/genmake_local.
    lines.append("grep -s '^USE_EXTENDED_SRC=' %s > genmake_local || true"
                 % shlex.quote(str(code.parent / "build" / "genmake_local")))
    mods = str(code)
    if overlay:
        mods = "%s %s" % (overlay, code)
    optfile = root / "tools" / "build_options" / comp_cfg["optfile"]
    # optfile_append: lines added after the compiler's optfile (genmake2 does
    # not take FFLAGS from the environment)
    if var_cfg.get("optfile_append"):
        wrapper = build.parent / "optfile"
        wrapper.write_text(". %s\n%s\n" % (shlex.quote(str(optfile)),
                                            "\n".join(var_cfg["optfile_append"])))
        optfile = wrapper
    genmake = [str(root / "tools" / "genmake2"), "-rootdir", str(root), "-mods", mods,
               "-of", str(optfile)]
    genmake += var_cfg["genmake"]
    steps = [("genmake2", " ".join(shlex.quote(a) for a in genmake)),
             ("depend", "make depend"),
             ("make", "make -j%d %s" % (jobs, var_cfg["target"])),
             # Link again: with full LTO (Enzyme variants) this step is the
             # optimisation of the whole program, Enzyme and code generation.
             ("relink", "rm -f %s && make %s" % (var_cfg["exe"], var_cfg["target"]))]
    for name, cmd in steps:
        lines.append("echo '@@ begin %s' $(date +%%s.%%N)" % name)
        lines.append("%s > %s.log 2>&1" % (cmd, name))
        lines.append("echo '@@ end %s' $(date +%%s.%%N)" % name)
    lines.append("echo '@@ fc_version' $(${FC:-gfortran} --version | head -n 1)")
    return "\n".join(lines) + "\n"


def makefile_flags(makefile):
    flags = {}
    keys = ("FC", "CC", "LINK", "DEFINES", "FFLAGS", "FOPTIM", "FNOOPT", "CFLAGS", "LIBS",
            "TAPENADE_FLAGS", "TAP_EXTRA")
    for line in makefile.read_text(errors="replace").splitlines():
        m = re.match(r"(\w+)\s*=\s*(.*)", line)
        if m and m.group(1) in keys and m.group(1) not in flags:
            flags[m.group(1)] = m.group(2).strip()
    return flags


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("experiment")
    ap.add_argument("variant")
    ap.add_argument("--jobs", type=int, default=len(os.sched_getaffinity(0)))
    ap.add_argument("--keep", action="store_true", help="do not delete an existing build tree")
    args = ap.parse_args()

    paths = common.env_paths()
    cfg = common.load_config()
    exp_cfg, var_cfg = common.lookup(cfg, args.experiment, args.variant)
    comp_cfg = cfg["compilers"][var_cfg["compiler"]]
    common.setup_of(exp_cfg, var_cfg)

    work = common.work_dir(paths, args.experiment, args.variant)
    build = work / "build"
    if build.exists() and not args.keep:
        shutil.rmtree(build)
    build.mkdir(parents=True, exist_ok=True)

    if (work / "ad_tool_times.txt").exists():
        (work / "ad_tool_times.txt").unlink()
    overlay_info = None
    overlay = None
    if "overlay" in var_cfg:
        overlay = work / "overlay"
        overlay_info = make_overlay(var_cfg["overlay"], paths["MITGCM_ROOT"],
                                    common.code_dir(paths, exp_cfg, var_cfg), overlay)
        overlay_info["name"] = var_cfg["overlay"]
    script = build_script(paths, exp_cfg, var_cfg, comp_cfg, build, args.jobs,
                          cfg["defaults"]["memory_limit_gb"], overlay)
    (work / "build.sh").write_text(script)
    t0 = time.monotonic()
    proc = subprocess.run(["bash", str(work / "build.sh")], capture_output=True, text=True)
    total = time.monotonic() - t0

    marks = {}
    fc_version = None
    for line in proc.stdout.splitlines():
        m = re.match(r"@@ (begin|end) (\w+) ([\d.]+)", line)
        if m:
            marks.setdefault(m.group(2), {})[m.group(1)] = float(m.group(3))
        elif line.startswith("@@ fc_version"):
            fc_version = line[len("@@ fc_version"):].strip()
    step_s = {k: v["end"] - v["begin"] for k, v in marks.items() if "end" in v}

    ad_tool_s = {}
    times = work / "ad_tool_times.txt"
    if times.exists():
        for line in times.read_text().split("\n"):
            if line.strip():
                tool, sec = line.split()
                ad_tool_s[tool] = ad_tool_s.get(tool, 0.0) + float(sec)

    exe = build / var_cfg["exe"]
    ok = proc.returncode == 0 and exe.exists()
    record = {
        "experiment": args.experiment, "variant": args.variant, "ok": ok,
        "returncode": proc.returncode, "total_s": total, "step_s": step_s, "ad_tool_s": ad_tool_s,
        "jobs": args.jobs, "fc_version": fc_version, "overlay": overlay_info, "exe": str(exe),
        "exe_bytes": exe.stat().st_size if exe.exists() else None,
        "flags": makefile_flags(build / "Makefile") if (build / "Makefile").exists() else {},
        "node": common.node_info(), "provenance": common.provenance(paths),
    }
    common.write_json(work / "build.json", record)

    print("%s %s: %s in %.0f s; steps %s; AD tool %s" % (
        args.experiment, args.variant, "built" if ok else "FAILED", total,
        {k: round(v, 1) for k, v in step_s.items()}, {k: round(v, 1) for k, v in ad_tool_s.items()}))
    if not ok:
        sys.stderr.write(proc.stderr[-2000:])
        for name in ("genmake2", "depend", "make", "relink"):
            log = build / (name + ".log")
            if name in marks and "end" not in marks[name] and log.exists():
                sys.stderr.write("---- tail of %s ----\n" % log)
                sys.stderr.write("\n".join(log.read_text(errors="replace").splitlines()[-40:]) + "\n")
        sys.exit(1)


if __name__ == "__main__":
    main()

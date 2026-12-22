"""Shared paths, configuration and small helpers. Python 3.7 or later, standard library only."""

import hashlib
import importlib.util
import json
import os
import re
import subprocess
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent


def env_paths():
    """Paths from toolchain/env.sh (the Slurm job template sources it)."""
    need = ["BENCH_ROOT", "MITGCM_ROOT", "LLVM_PREFIX", "ENZYME_PREFIX_BENCH", "TAPENADE_HOME",
            "NETCDF_PREFIX_FLANG"]
    missing = [k for k in need if k not in os.environ]
    if missing:
        raise SystemExit("source toolchain/env.sh first (missing %s)" % ", ".join(missing))
    return {k: Path(os.environ[k]) for k in need}


def load_config():
    with open(REPO / "harness" / "config.json") as f:
        return json.load(f)


def lookup(cfg, exp, variant):
    try:
        return cfg["experiments"][exp], cfg["variants"][variant]
    except KeyError as e:
        raise SystemExit("unknown experiment or variant: %s" % e)


def setup_of(exp_cfg, var_cfg):
    """The set-up (tap, ad, enz) of the experiment that the variant uses: the
    first of the variant's candidates that the experiment has."""
    wanted = var_cfg["setup"]
    for name in ([wanted] if isinstance(wanted, str) else wanted):
        if name in exp_cfg["code"]:
            return name
    raise SystemExit("experiment has no %s set-up" % wanted)


def code_dir(paths, exp_cfg, var_cfg):
    return (paths["MITGCM_ROOT"] / "verification" / exp_cfg["dir"]
            / exp_cfg["code"][setup_of(exp_cfg, var_cfg)])


def load_overlay(name):
    """The module overlays/NAME.py: make(root, code, out) writes the overlay
    files, and an optional unsupported(root, code) gives the reason why the
    overlay cannot be used for a code directory, or None."""
    spec = importlib.util.spec_from_file_location(
        "overlay_" + name.replace("-", "_"), REPO / "overlays" / (name + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def unsupported(paths, exp_cfg, var_cfg):
    """Why the variant cannot be built for the experiment, or None."""
    wanted = var_cfg["setup"]
    if not any(s in exp_cfg["code"] for s in ([wanted] if isinstance(wanted, str) else wanted)):
        return "no %s set-up" % wanted
    if "overlay" in var_cfg:
        mod = load_overlay(var_cfg["overlay"])
        if hasattr(mod, "unsupported"):
            return mod.unsupported(paths["MITGCM_ROOT"], code_dir(paths, exp_cfg, var_cfg))
    return None


def expand_variants(cfg, names):
    """Variant names, with @SET replaced by the members of variant_sets[SET]."""
    out = []
    for name in names:
        if name.startswith("@"):
            try:
                out += cfg["variant_sets"][name[1:]]
            except KeyError:
                raise SystemExit("unknown variant set %s" % name)
        else:
            out.append(name)
    return out


def work_dir(paths, exp, variant):
    return paths["BENCH_ROOT"] / "work" / exp / variant


def result_dir(paths, exp, variant):
    return paths["BENCH_ROOT"] / "results" / exp / variant


def git_rev(path):
    try:
        out = subprocess.run(["git", "-c", "safe.directory=*", "-C", str(path), "rev-parse", "HEAD"],
                             capture_output=True, text=True, check=True)
        return out.stdout.strip()
    except (subprocess.CalledProcessError, FileNotFoundError):
        return None


def file_sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()[:16]


def provenance(paths):
    lock = {}
    for line in (REPO / "toolchain" / "toolchain.lock").read_text().splitlines():
        m = re.match(r"(\w+)=(.*)", line)
        if m:
            lock[m.group(1)] = m.group(2)
    return {
        "mitgcm_rev": git_rev(paths["MITGCM_ROOT"]),
        "llvm_ref": lock.get("LLVM_REF"),
        "enzyme_ref": lock.get("ENZYME_REF"),
        "tapenade_version": lock.get("TAPENADE_VERSION"),
        "netcdf_c_version": lock.get("NETCDF_C_VERSION"),
        "netcdf_fortran_version": lock.get("NETCDF_FORTRAN_VERSION"),
        "harness_rev": git_rev(REPO),
        "config_sha": file_sha(REPO / "harness" / "config.json"),
    }


def node_info():
    model = None
    with open("/proc/cpuinfo") as f:
        for line in f:
            if line.startswith("model name"):
                model = line.split(":", 1)[1].strip()
                break
    mem_kb = None
    with open("/proc/meminfo") as f:
        for line in f:
            if line.startswith("MemTotal"):
                mem_kb = int(line.split()[1])
                break
    return {"host": os.uname().nodename, "cpu_model": model, "mem_total_kb": mem_kb,
            "kernel": os.uname().release, "slurm_job_id": os.environ.get("SLURM_JOB_ID")}


def write_json(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, indent=1, sort_keys=True) + "\n")
    tmp.replace(path)

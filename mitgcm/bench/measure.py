"""Run one process and measure wall time, CPU time, peak memory and tape files.

Peak memory is ru_maxrss from wait4 (what /usr/bin/time -v reports). The
process is also sampled through /proc for a memory timeline, and files that
match the tape patterns are sized at each sample, because an AD tape that is
written to disk does not show in the resident set.
"""

import glob
import os
import resource
import signal
import subprocess
import threading
import time


def exit_code(status):
    """os.waitstatus_to_exitcode, which needs Python 3.9 (a user's PATH may
    put an older Python first): the exit status, or minus the signal."""
    if os.WIFSIGNALED(status):
        return -os.WTERMSIG(status)
    return os.WEXITSTATUS(status)


def _status_kb(pid):
    rss = hwm = None
    try:
        with open("/proc/%d/status" % pid) as f:
            for line in f:
                if line.startswith("VmRSS:"):
                    rss = int(line.split()[1])
                elif line.startswith("VmHWM:"):
                    hwm = int(line.split()[1])
    except (FileNotFoundError, ProcessLookupError):
        pass
    return rss, hwm


def _tape_bytes(cwd, patterns):
    total = 0
    for pat in patterns:
        for name in glob.glob(os.path.join(cwd, pat)):
            try:
                total += os.path.getsize(name)
            except OSError:
                pass
    return total


def run_measured(cmd, cwd, stdout_path, cpu=None, tape_patterns=(), interval=0.5,
                 memory_limit_gb=None, env=None):
    """Run cmd in cwd, with the variables of env added to the environment.
    Returns a dict of measurements and the samples
    [(seconds, rss_kb, tape_bytes), ...]."""

    def child_setup():
        # flang keeps large local arrays on the stack
        resource.setrlimit(resource.RLIMIT_STACK,
                           (resource.RLIM_INFINITY, resource.RLIM_INFINITY))
        if memory_limit_gb:
            # The nodes have a tmpfs root and no Slurm memory limit: stop a
            # run before it takes the node down.
            lim = int(memory_limit_gb * 2 ** 30)
            resource.setrlimit(resource.RLIMIT_AS, (lim, lim))
        if cpu is not None:
            os.sched_setaffinity(0, {cpu})

    if cpu is not None:
        # keep the sampler off the measured core
        others = os.sched_getaffinity(0) - {cpu}
        if others:
            os.sched_setaffinity(0, others)

    samples = []
    peaks = {"hwm_kb": 0, "tape": 0}
    done = threading.Event()

    def sample(pid, t0):
        while True:
            rss, hwm = _status_kb(pid)
            tape = _tape_bytes(cwd, tape_patterns)
            if rss is not None:
                samples.append((round(time.monotonic() - t0, 3), rss, tape))
                peaks["hwm_kb"] = max(peaks["hwm_kb"], hwm or 0)
            peaks["tape"] = max(peaks["tape"], tape)
            if done.wait(interval):
                break

    with open(stdout_path, "wb") as out:
        t0 = time.monotonic()
        proc = subprocess.Popen(cmd, cwd=cwd, stdout=out, stderr=subprocess.STDOUT,
                                preexec_fn=child_setup, env=dict(os.environ, **(env or {})))
        sampler = threading.Thread(target=sample, args=(proc.pid, t0), daemon=True)
        sampler.start()
        # block in wait4: the wall time must not depend on the sampling interval
        _, status, usage = os.wait4(proc.pid, 0)
        now = time.monotonic() - t0
        done.set()
        sampler.join()
        proc.returncode = exit_code(status)
    hwm_kb = peaks["hwm_kb"]
    tape_peak = peaks["tape"]

    sig = -proc.returncode if proc.returncode < 0 else None
    return {
        "wall_s": now,
        "user_s": usage.ru_utime,
        "sys_s": usage.ru_stime,
        "maxrss_kb": usage.ru_maxrss,
        "minflt": usage.ru_minflt,
        "majflt": usage.ru_majflt,
        "sampled_hwm_kb": hwm_kb,
        "tape_peak_bytes": tape_peak,
        "returncode": proc.returncode,
        "signal": signal.Signals(sig).name if sig else None,
        "cpu": cpu,
        "memory_limit_gb": memory_limit_gb,
    }, samples

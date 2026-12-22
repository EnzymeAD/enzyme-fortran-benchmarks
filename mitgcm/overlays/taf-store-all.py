"""Overlay taf-store-all: TAF adjoint that keeps every time step in memory.

MITgcm-AD v2 (Table 3) timed TAF with "checkpointing intervals optimized to
hold the maximum number of timesteps in memory". The shipped tamc.h files use
three-level checkpointing with a short inner loop (global_oce_latlon 3,
global_ocean.cs32x15 2, tutorial_global_oce_biogeo 1), which recomputes most
steps. This overlay copies the experiment's tamc.h and, in the branch with
ALLOW_TAMC_CHECKPOINTING, sets

    nchklev_1 = TAF_NCHKLEV_1 (the inner loop, held in memory)
    nchklev_2 = TAF_NCHKLEV_2 (default 1)
    nchklev_3 = nchklev_4 = 1

from the environment of the build, so that a run of up to TAF_NCHKLEV_1
steps stores every step in memory and recomputes none. The tape of the inner
loop is static storage of nchklev_1 steps: size it to the run
(harness/taf_runs.sh does), not larger. If nchklev_1 steps do not fit in
memory, TAF_NCHKLEV_2 > 1 splits the run into nchklev_2 segments
(two-level checkpointing, one forward recomputation of each segment).
Both are recorded in build.json.

Each edit looks for its anchor and stops the build if it is not found.
"""

import os
import re


def levels():
    if not os.environ.get("TAF_NCHKLEV_1"):
        raise SystemExit("overlay taf-store-all: set TAF_NCHKLEV_1 (the steps held in memory)")
    return int(os.environ["TAF_NCHKLEV_1"]), int(os.environ.get("TAF_NCHKLEV_2") or 1)

BEGIN = "#ifdef ALLOW_TAMC_CHECKPOINTING\n"
END = "#else /* ALLOW_TAMC_CHECKPOINTING undefined */"
PARAM = re.compile(r"(PARAMETER\(\s*nchklev_(\d)\s*=\s*)(\d+)(\s*\))")


def unsupported(root, code):
    if not (code / "tamc.h").exists():
        return "no tamc.h in %s" % code
    return None


def make(root, code, out):
    text = (code / "tamc.h").read_text()
    if text.count(BEGIN) != 1:
        raise SystemExit("overlay taf-store-all: %r found %d times in tamc.h, not once"
                         % (BEGIN, text.count(BEGIN)))
    i = text.index(BEGIN)
    j = text.find(END, i)
    if j < 0:
        raise SystemExit("overlay taf-store-all: no %r after %r in tamc.h" % (END, BEGIN))
    block = text[i:j]
    n1, n2 = levels()
    seen = {}

    def repl(m):
        level = int(m.group(2))
        value = n1 if level == 1 else n2 if level == 2 else 1
        seen.setdefault(level, []).append(int(m.group(3)))
        return "%s%d%s" % (m.group(1), value, m.group(4))

    block = PARAM.sub(repl, block)
    if 1 not in seen:
        raise SystemExit("overlay taf-store-all: no nchklev_1 in the checkpointing branch of tamc.h")
    (out / "tamc.h").write_text(text[:i] + block + text[j:])
    return {"tamc.h": str(code.relative_to(root) / "tamc.h"), "nchklev_1": n1, "nchklev_2": n2,
            "shipped": {"nchklev_%d" % k: v for k, v in sorted(seen.items())}}

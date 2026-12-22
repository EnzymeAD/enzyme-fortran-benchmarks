"""Overlay enzyme-time-loop-rule: the checkpointed time loop of the Enzyme
adjoint, EnzymeAD/MITgcm#32 (ALLOW_ENZYME_TIME_LOOP_RULE).

The PR ships code_enzckpt directories (only CPP_OPTIONS.h, with one added
#define) for tutorial_tracer_adjsens and global_ocean.cs32x15. This overlay
makes the same file for any experiment: the experiment's CPP_OPTIONS.h, else
model/inc's, with the #define before the closing #endif. Where the experiment
has a code_enzckpt, the result must be identical to its file.

The number of snapshots is a run-time setting (ENZYME_CKPT_SNAPSHOTS, the
variant's run_env in harness/config.json).

The rule stops with an error when OBSFIT is compiled in, so the overlay
refuses those experiments. ECCO and PROFILES are supported since
EnzymeAD/MITgcm f6451adc3d0a (ENZ_TIME_STEP makes their in-loop calls).
"""

import re

DEFINE = ("C o Enzyme adjoint: checkpointed time loop as a custom rule (pkg/enzyme)\n"
          "#define ALLOW_ENZYME_TIME_LOOP_RULE\n\n")
END = "#endif /* CPP_OPTIONS_H */"
UNSUPPORTED = ("obsfit",)


def unsupported(root, code):
    # without the PR the option would be ignored and give the plain Enzyme adjoint
    if not (root / "pkg" / "enzyme" / "enzyme_ckpt.c").exists() or \
            "ENZ_CKPT_TIME_LOOP" not in (root / "model" / "src" / "the_main_loop.F").read_text():
        return "the pinned MITgcm lacks EnzymeAD/MITgcm#32 (pkg/enzyme/enzyme_ckpt.c)"
    conf = code / "packages.conf"
    if conf.exists():
        pkgs = {w.lower() for line in conf.read_text().splitlines()
                if not line.lstrip().startswith("#") for w in line.split()}
        bad = set(UNSUPPORTED)
        step = (root / "pkg" / "enzyme" / "enzyme_time_step.F").read_text()
        if "COST_AVERAGESFIELDS" not in step:
            bad |= {"ecco", "profiles"}    # the rule before f6451adc3d0a
        bad = sorted(pkgs & bad)
        if bad:
            return "%s compiles in %s, which the time-loop rule does not support" % (
                code.relative_to(root), ", ".join(bad))
    return None


def make(root, code, out):
    src = code / "CPP_OPTIONS.h"
    if not src.exists():
        src = root / "model" / "inc" / "CPP_OPTIONS.h"
    text = src.read_text()
    if text.count(END) != 1:
        raise SystemExit("overlay enzyme-time-loop-rule: %s does not end with %r" % (src, END))
    if re.search(r"^#\s*(define|undef)\s+ALLOW_ENZYME_TIME_LOOP_RULE", text, re.M):
        raise SystemExit("overlay enzyme-time-loop-rule: %s already sets the option" % src)
    i = text.index(END)
    text = text[:i] + DEFINE + text[i:]
    (out / "CPP_OPTIONS.h").write_text(text)

    shipped = code.parent / "code_enzckpt" / "CPP_OPTIONS.h"
    if shipped.exists() and shipped.read_text() != text:
        raise SystemExit("overlay enzyme-time-loop-rule: the CPP_OPTIONS.h made from %s "
                         "differs from %s" % (src, shipped))
    return {"CPP_OPTIONS.h": str(src.relative_to(root)),
            "matches_code_enzckpt": shipped.exists()}

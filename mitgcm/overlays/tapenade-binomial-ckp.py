"""Overlay tapenade-binomial-ckp: binomial checkpointing of the time loop in
the Tapenade adjoint, as in MITgcm/MITgcm#1062 (head 5bdbbe22b3).

The overlay is made from the pinned MITgcm tree at build time:

- the_main_loop.F includes TAPENADE_OPTIONS.h and puts the Tapenade
  directive `C$AD BINOMIAL-CKP` immediately before the time-stepping loop of
  the build without TAMC checkpointing;
- TAPENADE_OPTIONS.h (the experiment's own, else pkg/tapenade's) defines
  ALLOW_TAPENADE_BINOMIAL_CKP with at most TAP_BINOMIAL_NSNAP = 40 snapshots.

Each edit looks for its anchor and stops the build if it is not found once.
"""

INCLUDE_AFTER = '#ifdef ALLOW_AUTODIFF\n# include "AUTODIFF_OPTIONS.h"\n#endif\n'
INCLUDE = '#ifdef ALLOW_TAPENADE\n# include "TAPENADE_OPTIONS.h"\n#endif\n'
TAMC_ELSE = "# else /* ALLOW_TAMC_CHECKPOINTING  undefined */\n"
LOOP = "      DO iloop = 1, nTimeSteps\n"
DIRECTIVE = (
    "#  ifdef ALLOW_TAPENADE_BINOMIAL_CKP\n"
    "C--   Tapenade directive (must immediately precede the time-stepping loop):\n"
    "C     binomial checkpointing with: sequence length + 1, max number of\n"
    "C     snapshots, index of first iteration.\n"
    "C$AD BINOMIAL-CKP nTimeSteps+1 TAP_BINOMIAL_NSNAP 1\n"
    "#  endif\n")
OPTIONS_END = "#endif /* ALLOW_TAPENADE */\n"
OPTIONS = """C o Use binomial (Griewank-Walther "revolve") checkpointing for the adjoint
C   of the main time-stepping loop (in the_main_loop.F). At most
C   TAP_BINOMIAL_NSNAP snapshots of the model state are kept at any time,
C   at the cost of re-computing some of the forward time-steps (which also
C   repeats their output, e.g., monitor). No re-computation occurs as long
C   as nTimeSteps <= TAP_BINOMIAL_NSNAP + 1.
C   If undefined, Tapenade stores one snapshot of the model state per
C   time-step, so that the memory used by the adjoint grows linearly with
C   nTimeSteps.
C   Note: Tapenade support code (adBinomial.c) limits TAP_BINOMIAL_NSNAP
C   to 98 at most.
#define ALLOW_TAPENADE_BINOMIAL_CKP
#ifndef TAP_BINOMIAL_NSNAP
# define TAP_BINOMIAL_NSNAP 40
#endif

"""


def _once(text, anchor, what):
    if text.count(anchor) != 1:
        raise SystemExit("overlay tapenade-binomial-ckp: %s found %d times, not once"
                         % (what, text.count(anchor)))
    return text.index(anchor)


def make(root, code, out):
    if (code / "the_main_loop.F").exists():
        raise SystemExit("overlay tapenade-binomial-ckp: %s has its own the_main_loop.F" % code)
    loop = (root / "model" / "src" / "the_main_loop.F").read_text()
    i = _once(loop, INCLUDE_AFTER, "the AUTODIFF_OPTIONS.h include") + len(INCLUDE_AFTER)
    loop = loop[:i] + INCLUDE + loop[i:]
    # the first loop after the start of the build without TAMC checkpointing
    start = _once(loop, TAMC_ELSE, "the branch without TAMC checkpointing")
    j = loop.find(LOOP, start)
    if j < 0:
        raise SystemExit("overlay tapenade-binomial-ckp: no time loop after %r" % TAMC_ELSE)
    loop = loop[:j] + DIRECTIVE + loop[j:]
    (out / "the_main_loop.F").write_text(loop)

    src = code / "TAPENADE_OPTIONS.h"
    if not src.exists():
        src = root / "pkg" / "tapenade" / "TAPENADE_OPTIONS.h"
    opts = src.read_text()
    k = _once(opts, OPTIONS_END, "the end of ALLOW_TAPENADE")
    (out / "TAPENADE_OPTIONS.h").write_text(opts[:k] + OPTIONS + opts[k:])
    return {"the_main_loop.F": "model/src", "TAPENADE_OPTIONS.h": str(src.relative_to(root)),
            "TAP_BINOMIAL_NSNAP": 40}

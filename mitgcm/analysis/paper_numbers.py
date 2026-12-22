#!/usr/bin/env python3
"""The MITgcm numbers of the paper, from the result files of the runs of
harness/paper_runs.sh at the pins of toolchain/toolchain.lock.

Writes to OUT_DIR:
  table_tools.csv, table_mitgcm.csv
              Tables 3 and 4 of the paper, the overhead tables (empty cell:
              no result), for pgfplotstable
  cs32_scaling.csv
              Figure 2 of the paper, the scaling figure: one row per step count, wall time and peak
              memory per variant (nan: no result), for pgfplots
  paper_pgf.tex
              the two tables and the figure drawn from those files with
              pgfplotstable and pgfplots, to \\input or copy into the paper
  paper.json  every number, including those quoted in the text, with the
              medians, run counts and gradient checks they come from

and prints a summary of the numbers (table rows, figure coordinates, the
numbers quoted in the text, gradient checks).

A cell is the median of the timed repetitions (warm-ups left out) of one
experiment, variant and step count, and needs all of them (defaults.repetitions); overhead is the adjoint's median wall
time over the forward model's. Only results at the pinned MITgcm and LLVM
commits are used, and for Enzyme at the pinned Enzyme commit. A missing or
failed cell is "--".

With --any-pins the latest result of each cell is used whatever its pins
(an interim filling before the runs at the pins exist); paper.json and
the summary then list the MITgcm and Enzyme commits of every cell.

Usage: paper_numbers.py OUT_DIR [--any-pins]   (with toolchain/env.sh sourced)
"""

import csv
import json
import os
import re
import statistics
import sys
from collections import defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "harness"))
import common  # noqa: E402

GIB = 2 ** 20  # maxrss is in kB

# Table 3 of the paper (tab:bench:tapenade): the experiments and step counts
# of Table 3 of MITgcm-AD v2. The TAF results (tafmem-flang: every step in
# memory) come from BENCH_TAF_ROOT (harness/taf_runs.sh, run by a user with
# TAF), over our forward runs.
AD_V2 = [("global_oce_latlon.w_exf", "global\\_with\\_exf", 100),
         ("global_ocean.cs32x15", "global\\_ocean.cs32x15", 360),
         ("tutorial_global_oce_biogeo", "global\\_oce\\_biogeo", 60)]
# Table 4 of the paper (tab:bench:mitgcm): the rows in the paper's order and their step counts
# (harness/paper_runs.sh).
ROWS = [("tutorial_tracer_adjsens", 64), ("tutorial_global_oce_optim", 80),
        ("global_ocean.90x40x15", 80), ("bottom_ctrl_5x5", 800),
        ("1D_ocean_ice_column", 80), ("global_oce_latlon", 64),
        ("global_oce_latlon.w_exf", 100), ("obcs_ctrl", 64), ("hs94.1x64x5", 80),
        ("global_oce_biogeo_bling", 32), ("lab_sea", 64), ("global_ocean.cs32x15", 360),
        ("offline_exf_seaice", 480), ("isomip", 40), ("tutorial_global_oce_biogeo", 60),
        ("tutorial_dic_adjoffline", 20), ("halfpipe_streamice", 24)]
CS32 = "global_ocean.cs32x15"
FIG_VARIANTS = [("fwd-flang", "Primal"), ("tap-flang", "Tapenade"),
                ("tapbin-flang", "Tapenade + binomial"), ("enz-flang", "Enzyme"),
                ("enzckpt-flang", "Enzyme + binomial")]
NOCK = ["lab_sea", "global_oce_latlon.w_exf"]


def tex(name):
    return name.replace("_", "\\_")


def fit(points):
    """Least-squares slope and intercept of {x: y}."""
    xs = sorted(points)
    if len(xs) < 2:
        return None, None
    mx = sum(xs) / len(xs)
    my = sum(points[x] for x in xs) / len(xs)
    slope = sum((x - mx) * (points[x] - my) for x in xs) / sum((x - mx) ** 2 for x in xs)
    return slope, my - slope * mx


def write_csv(out, data):
    """The tables and the figure as CSV files for pgfplotstable and pgfplots.
    Overheads are rounded to one decimal, as printed; the figure keeps four
    significant digits."""
    def r1(v):
        return "" if v is None else "%.1f" % v

    def g(v):
        return "" if v is None else "%.4g" % v

    # TAF, Tapenade and Enzyme, all measured here: overheads over the forward
    # run, wall times (median, s) and peak memory (GiB). TAF keeps every step
    # in memory (cs32x15: 45 steps x 8); Tapenade and Enzyme use binomial
    # checkpointing with 40 snapshots.
    with open(out / "table_tools.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["experiment", "label", "steps", "taf", "tapenade", "enzyme",
                    "fwd_wall_s", "taf_wall_s", "tapenade_wall_s", "enzyme_wall_s",
                    "fwd_mem_gib", "taf_mem_gib", "tapenade_mem_gib", "enzyme_mem_gib"])
        for r, (_, label, _) in zip(data["tables"]["tapenade"], AD_V2):
            w.writerow([r["experiment"], label, r["steps"], r1(r["taf"]), r1(r["tapenade"]),
                        r1(r["enzyme"])]
                       + [g(r[k]) for k in ("fwd_wall_s", "taf_wall_s", "tapenade_wall_s",
                                            "enzyme_wall_s", "fwd_mem_gib", "taf_mem_gib",
                                            "tapenade_mem_gib", "enzyme_mem_gib")])
    with open(out / "table_mitgcm.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["experiment", "label", "steps", "tapenade", "enzyme",
                    "fwd_wall_s", "tapenade_wall_s", "enzyme_wall_s"])
        for r in data["tables"]["mitgcm"]:
            wall = [r[k] and "%.4g" % r[k]["wall_s"] or ""
                    for k in ("fwd_cell", "tapenade_cell", "enzyme_cell")]
            w.writerow([r["experiment"], tex(r["experiment"]), r["steps"],
                        r1(r["tapenade"]), r1(r["enzyme"])] + wall)
    steps = sorted({s for cells in data["figure"].values() for s in cells})
    keys = [v.split("-")[0] for v, _ in FIG_VARIANTS]
    with open(out / "cs32_scaling.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["steps"] + ["%s_wall_s" % k for k in keys] + ["%s_mem_gib" % k for k in keys])
        for st in steps:
            cells = [data["figure"][v].get(st) for v, _ in FIG_VARIANTS]
            w.writerow([st] + ["%.4g" % c["wall_s"] if c else "nan" for c in cells]
                       + ["%.4g" % (c["rss_gib"] + c["tape_gib"]) if c else "nan" for c in cells])


# The tables and the figure drawn from the CSV files. Needs \usepackage{pgfplots,
# pgfplotstable} and \usepgfplotslibrary{groupplots}; the colours
# cPrimal, cTap, cTapbin, cEnz and cEnzck are the paper's.
PGF = r"""% Generated by analysis/paper_numbers.py: the MITgcm tables and the
% cs32x15 scaling figure, drawn from table_tools.csv, table_mitgcm.csv and
% cs32_scaling.csv (set \mitgcmdata to their directory).
\providecommand{\mitgcmdata}{data/mitgcm}
\pgfplotstableset{
  mitgcm overhead/.style={
    col sep=comma, string type, empty cells with={--},
    columns/label/.style={column name={Experiment}, column type={l}},
    columns/steps/.style={column name={Steps}, column type={r|}},
    columns/taf/.style={column name={TAF}, column type={r}},
    columns/tapenade/.style={column name={Tapenade}, column type={r}},
    columns/enzyme/.style={column name={Enzyme}, column type={r}},
    every head row/.style={after row=\hline},
  }}

% Table 3, tab:bench:tapenade: TAF, Tapenade and Enzyme, all measured here
\pgfplotstabletypeset[mitgcm overhead, columns/steps/.style={column name={Steps}, column type={r|}},
  columns={label,steps,taf,tapenade,enzyme}]{\mitgcmdata/table_tools.csv}

% Table 4, tab:bench:mitgcm
\pgfplotstabletypeset[mitgcm overhead,
  columns={label,steps,tapenade,enzyme}]{\mitgcmdata/table_mitgcm.csv}

% Figure 2, fig:bench:cs32scaling
\begin{tikzpicture}
\begin{groupplot}[group style={group size=2 by 1, horizontal sep=2cm},
  width=0.45\textwidth, height=5.5cm, xmode=log, ymode=log, log basis x=10,
  xtick={5,10,20,45,90,180,360}, xticklabels={5,10,20,45,90,180,360},
  xlabel={Time steps}, grid=major, grid style={gray!20},
  unbounded coords=discard,
  every axis plot/.append style={thick, mark size=2pt},
  table/col sep=comma, table/x=steps]
\nextgroupplot[ylabel={Wall time (s)}, legend to name=cslegend, legend columns=5]
\addplot[color=cPrimal, mark=square*, densely dotted] table[y=fwd_wall_s]{\mitgcmdata/cs32_scaling.csv}; \addlegendentry{Primal}
\addplot[color=cTap, mark=triangle*, solid] table[y=tap_wall_s]{\mitgcmdata/cs32_scaling.csv}; \addlegendentry{Tapenade}
\addplot[color=cTapbin, mark=diamond*, dashed] table[y=tapbin_wall_s]{\mitgcmdata/cs32_scaling.csv}; \addlegendentry{Tapenade + binomial}
\addplot[color=cEnz, mark=*, solid] table[y=enz_wall_s]{\mitgcmdata/cs32_scaling.csv}; \addlegendentry{Enzyme}
\addplot[color=cEnzck, mark=o, dashed] table[y=enzckpt_wall_s]{\mitgcmdata/cs32_scaling.csv}; \addlegendentry{Enzyme + binomial}
\nextgroupplot[ylabel={Peak memory (GiB)}]
\addplot[color=cPrimal, mark=square*, densely dotted] table[y=fwd_mem_gib]{\mitgcmdata/cs32_scaling.csv};
\addplot[color=cTap, mark=triangle*, solid] table[y=tap_mem_gib]{\mitgcmdata/cs32_scaling.csv};
\addplot[color=cTapbin, mark=diamond*, dashed] table[y=tapbin_mem_gib]{\mitgcmdata/cs32_scaling.csv};
\addplot[color=cEnz, mark=*, solid] table[y=enz_mem_gib]{\mitgcmdata/cs32_scaling.csv};
\addplot[color=cEnzck, mark=o, dashed] table[y=enzckpt_mem_gib]{\mitgcmdata/cs32_scaling.csv};
\end{groupplot}
\end{tikzpicture}\\
\pgfplotslegendfromname{cslegend}
"""


def main():
    out = Path(sys.argv[1])
    any_pins = "--any-pins" in sys.argv[2:]
    out.mkdir(parents=True, exist_ok=True)
    paths = common.env_paths()
    pin = common.provenance(paths)
    lock = (common.REPO / "toolchain" / "toolchain.lock").read_text()
    def lock_refs(name):
        m = re.search(r"^%s=(.*)$" % name, lock, re.M)
        return set(m.group(1).replace('"', "").split()) if m else set()
    # MITgcm commits whose results count as results at the pin: the pin, the
    # commits with the same tree, and for all but enzckpt-* the commits that
    # differ only in the checkpointed time loop (toolchain.lock)
    same = lock_refs("MITGCM_REF") | lock_refs("MITGCM_EQUIV_REFS")
    nockpt_equiv = lock_refs("MITGCM_NOCKPT_EQUIV_REFS")
    reps = common.load_config()["defaults"]["repetitions"]

    def at_pins(r):
        p = r["provenance"]
        if any_pins:
            return True
        if r.get("mode") == "timed" and not r.get("run_root"):
            return False    # timed on the shared file system (before the RAM disk)
        rev_ok = p["mitgcm_rev"] in same | {pin["mitgcm_rev"]} or (
            p["mitgcm_rev"] in nockpt_equiv and not r["variant"].startswith("enzckpt"))
        return (rev_ok and p["llvm_ref"] == pin["llvm_ref"]
                and (not r["variant"].startswith("enz") or p["enzyme_ref"] == pin["enzyme_ref"]))

    runs = defaultdict(list)     # (experiment, variant, steps) -> measures of timed reps
    revs = defaultdict(set)      # (experiment, variant, steps) -> (MITgcm, Enzyme) commits
    failed = defaultdict(int)
    ckpt = defaultdict(list)     # (experiment, steps) -> rule reports
    gates = {}
    # TAF results come from the run of a user with TAF (harness/taf_runs.sh):
    # BENCH_TAF_ROOT, only its tafmem-* variants (the forward model is ours)
    taf_root = os.environ.get("BENCH_TAF_ROOT")
    paths_json = sorted((paths["BENCH_ROOT"] / "results").glob("*/*/*.json"))
    if taf_root:
        paths_json += sorted(Path(taf_root, "results").glob("*/tafmem-*/*.json"))
    for path in paths_json:
        r = json.loads(path.read_text())
        if not at_pins(r):
            continue
        if r["mode"] == "gate":
            g = r["grdchk"]
            gates[(r["experiment"], r["variant"])] = {
                "ok": r["ok"], "points": len(g), "steps": r["steps"], "fc": r["fc"],
                "max_fd_mismatch": max((abs(p["one_minus_ratio"]) for p in g), default=None),
                "ckpt": r.get("ckpt"), "grdchk": g}
            continue
        key = (r["experiment"], r["variant"], r["steps"])
        if not r["ok"]:
            failed[key] += 1
        elif not r["warmup"]:
            runs[key].append(r["measure"])
            p = r["provenance"]
            revs[key].add((p["mitgcm_rev"][:12],
                           p["enzyme_ref"][:12] if r["variant"].startswith("enz") else "-"))
            if r.get("ckpt"):
                ckpt[(r["experiment"], r["steps"])].append(r["ckpt"])

    def cell(exp, variant, steps):
        ms = runs.get((exp, variant, steps))
        if not ms or len(ms) < reps:
            return None    # no result, or an incomplete set of repetitions
        return {"n": len(ms), "failed": failed.get((exp, variant, steps), 0),
                "pins": sorted(revs[(exp, variant, steps)]),
                "wall_s": statistics.median(m["wall_s"] for m in ms),
                "rss_gib": statistics.median(m["maxrss_kb"] for m in ms) / GIB,
                "tape_gib": max(m["tape_peak_bytes"] for m in ms) / 2 ** 30}

    def overhead(exp, variant, steps):
        a, f = cell(exp, variant, steps), cell(exp, "fwd-flang", steps)
        return a["wall_s"] / f["wall_s"] if a and f else None

    def mem(c):
        return c and c["rss_gib"] + c["tape_gib"]

    def num(v, fmt="%.1f"):
        return "--" if v is None else fmt % v

    data = {"pins": pin, "tables": {}, "figure": {}, "text": {}, "gates": {}, "ckpt": {}}
    lines = ["%% Generated by analysis/paper_numbers.py; pins: MITgcm %s, LLVM %s, Enzyme %s"
             % (pin["mitgcm_rev"][:12], pin["llvm_ref"][:12], pin["enzyme_ref"][:12])]
    if any_pins:
        lines.append("% INTERIM (--any-pins): the latest result of each cell, whatever its pins;"
                     " the commits of each cell are listed at the end")
    lines.append("")
    data["any_pins"] = any_pins

    lines.append("% Table 3, tab:bench:tapenade")
    rows = []
    for exp, label, steps in AD_V2:
        tap, enz = overhead(exp, "tapbin-flang", steps), overhead(exp, "enzckpt-flang", steps)
        taf = overhead(exp, "tafmem-flang", steps)
        fwd = cell(exp, "fwd-flang", steps)
        tc = cell(exp, "tafmem-flang", steps)
        rows.append({"experiment": exp, "steps": steps, "taf": taf,
                     "tapenade": tap, "enzyme": enz,
                     "fwd_wall_s": fwd and fwd["wall_s"],
                     "taf_wall_s": tc and tc["wall_s"],
                     "tapenade_wall_s": cell(exp, "tapbin-flang", steps) and cell(exp, "tapbin-flang", steps)["wall_s"],
                     "enzyme_wall_s": cell(exp, "enzckpt-flang", steps) and cell(exp, "enzckpt-flang", steps)["wall_s"],
                     "tapenade_mem_gib": mem(cell(exp, "tapbin-flang", steps)),
                     "enzyme_mem_gib": mem(cell(exp, "enzckpt-flang", steps)),
                     "fwd_mem_gib": mem(fwd),
                     "taf_mem_gib": mem(tc)})
        lines.append("        %-24s & %3d & %4s & %4s & %s \\\\" % (
            label, steps, num(taf), num(tap), num(enz)))
    data["tables"]["tapenade"] = rows
    lines.append("% Text: our forward runs and TAF adjoints of these rows (median wall time, s)")
    lines.append("%% forward %s; TAF %s" % (
        ", ".join(num(r["fwd_wall_s"], "%.3g") for r in rows),
        ", ".join(num(r["taf_wall_s"], "%.3g") for r in rows)))
    lines.append("")

    lines.append("% Table 4, tab:bench:mitgcm")
    rows = []
    for exp, steps in ROWS:
        tap, enz = overhead(exp, "tapbin-flang", steps), overhead(exp, "enzckpt-flang", steps)
        rows.append({"experiment": exp, "steps": steps, "tapenade": tap, "enzyme": enz,
                     "tapenade_cell": cell(exp, "tapbin-flang", steps),
                     "enzyme_cell": cell(exp, "enzckpt-flang", steps),
                     "fwd_cell": cell(exp, "fwd-flang", steps)})
        lines.append("        %s & %d & %s & %s \\\\" % (tex(exp), steps, num(tap), num(enz)))
        rep = ckpt.get((exp, steps))
        if rep:
            data["ckpt"][exp] = rep[0]
    data["tables"]["mitgcm"] = rows
    lines.append("")

    lines.append("% Figure 2, fig:bench:cs32scaling: wall time (s), then peak memory (GiB;")
    lines.append("% Tapenade: resident plus the tape spilled to disk)")
    for variant, name in FIG_VARIANTS:
        cells = {s: cell(CS32, variant, s) for s in (5, 10, 20, 45, 90, 180, 360)}
        cells = {s: c for s, c in cells.items() if c}
        data["figure"][variant] = cells
        lines.append("%% %s" % name)
        lines.append("coordinates {%s};" % " ".join(
            "(%d,%.4g)" % (s, c["wall_s"]) for s, c in sorted(cells.items())))
        lines.append("coordinates {%s};" % " ".join(
            "(%d,%.4g)" % (s, c["rss_gib"] + c["tape_gib"]) for s, c in sorted(cells.items())))
        spill = [s for s, c in sorted(cells.items()) if c["tape_gib"] > 0]
        if spill:
            lines.append("%% tape on disk at %s steps" % ", ".join(map(str, spill)))
        fails = sorted(s for (e, v, s), n in failed.items() if e == CS32 and v == variant)
        if fails:
            lines.append("%% failed at %s steps" % ", ".join(map(str, fails)))
    lines.append("")

    lines.append("% Text: memory per step, plain Enzyme against Tapenade without per-call")
    lines.append("% checkpointing (tapnock), slope of median peak RSS plus tape on disk")
    for exp in NOCK:
        slopes = {}
        for variant in ("tapnock-flang", "enz-flang"):
            # resident memory plus the tape Tapenade spilled to disk
            pts = {s: c["rss_gib"] + c["tape_gib"] for (e, v, s) in list(runs)
                   if e == exp and v == variant for c in [cell(e, v, s)]}
            slopes[variant] = fit(pts)[0]
            slopes[variant + "_steps"] = sorted(pts)
        t, e = slopes["tapnock-flang"], slopes["enz-flang"]
        ratio = e / t if t and e else None
        data["text"]["nock_" + exp] = dict(slopes, ratio=ratio,
                                           gate=gates.get((exp, "tapnock-flang")))
        lines.append("%% %s: Enzyme %s GiB/step, Tapenade %s GiB/step, ratio %s" % (
            exp, num(e, "%.4f"), num(t, "%.4f"), num(ratio, "%.2f")))
    lines.append("")

    lines.append("% Gradient checks (largest |1 - finite difference / adjoint|)")
    for (exp, variant), g in sorted(gates.items()):
        data["gates"]["%s--%s" % (exp, variant)] = g
        lines.append("%% %-28s %-14s %s %s" % (exp, variant, "pass" if g["ok"] else "FAIL",
                                                num(g["max_fd_mismatch"], "%.2g")))
    lines.append("")
    lines.append("% Checkpointed time loop, as the rule reported it (table step counts)")
    for exp, rep in sorted(data["ckpt"].items()):
        lines.append("%% %-28s snapshots=%d forward_steps=%d taped_steps=%d snapshot=%.0f MB" % (
            exp, rep["snapshots"], rep["forward_steps"], rep["taped_steps"],
            rep["snapshot_bytes"] / 1e6))

    if any_pins:
        lines.append("")
        lines.append("% Commits of each cell (MITgcm, Enzyme)")
        for key in sorted(revs):
            lines.append("%% %-28s %-14s %4d  %s" % (key + (" ".join("/".join(x) for x in sorted(revs[key])),)))
    write_csv(out, data)
    (out / "paper_pgf.tex").write_text(PGF)
    (out / "paper.json").write_text(json.dumps(data, indent=1, default=str))
    print("\n".join(lines))


if __name__ == "__main__":
    main()

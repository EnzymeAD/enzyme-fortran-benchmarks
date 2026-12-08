#!/usr/bin/env python3
"""Compare two Fiats trained-model JSON files numerically.

Usage: compare_models.py [--rtol R] [--atol A] REFERENCE ENZYME

Prints the number of numeric values, the maximum absolute and relative
differences, and exits non-zero if the number of values differs or any value
differs by more than atol + rtol*|reference| (defaults 1e-6 and 1e-5).
"""
import re
import sys

# Fiats writes JSON that is not strictly valid (e.g. "0."), so tokenise
# instead of parsing: split into numeric tokens and the text between them.
NUMBER = re.compile(r"(?<![\w\"])[-+]?(?:\d+\.?\d*|\.\d+)(?:[eEdD][-+]?\d+)?(?![\w\"])")


def tokenise(path):
    text = open(path).read()
    numbers = [float(m.group().lower().replace("d", "e")) for m in NUMBER.finditer(text)]
    skeleton = NUMBER.sub("#", text)
    return skeleton, numbers


def main():
    args = sys.argv[1:]
    rtol, atol = 1e-5, 1e-6
    if "--rtol" in args:
        i = args.index("--rtol")
        rtol = float(args[i + 1])
        del args[i : i + 2]
    if "--atol" in args:
        i = args.index("--atol")
        atol = float(args[i + 1])
        del args[i : i + 2]
    ref_file, enz_file = args
    ref_skel, ref = tokenise(ref_file)
    enz_skel, enz = tokenise(enz_file)
    name = enz_file.rsplit("/", 1)[-1]
    # Metadata (e.g. compilation date) may legitimately differ; only the
    # numeric content and its count are compared.
    if len(ref) != len(enz):
        print(f"{name}: number of values differs ({len(ref)} vs {len(enz)})")
        return 1
    n = len(ref)
    bad = 0
    max_abs = max_rel = 0.0
    for r, e in zip(ref, enz):
        d = abs(e - r)
        max_abs = max(max_abs, d)
        max_rel = max(max_rel, d / max(abs(r), 1e-30))
        if d > atol + rtol * abs(r):
            bad += 1
    print(f"{name}: {n} values, max abs diff {max_abs:.3e}, max rel diff {max_rel:.3e}, "
          f"{bad} outside atol={atol:g} + rtol={rtol:g}*|ref|")
    return 1 if bad else 0


sys.exit(main())

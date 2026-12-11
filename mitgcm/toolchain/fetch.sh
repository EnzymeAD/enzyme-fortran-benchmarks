#!/bin/bash
# Fetch the pinned sources and small tools. Light work: runs on the login
# node, which has network access. Builds are Slurm jobs (toolchain/submit.sh).
#
# Usage: fetch.sh [TAPENADE_DIR]
#   TAPENADE_DIR  an unpacked tapenade_3.16 directory to install (optional
#                 if $TAPENADE_HOME exists already)

set -euo pipefail
. "$(dirname "$0")/env.sh"

mkdir -p "$SRC_DIR" "$BUILD_DIR" "$BENCH_ROOT/install" "$BENCH_ROOT/logs"

# fetch_pin DIR REPO REF: check out exactly REF, shallow
fetch_pin() {
  local dir=$1 repo=$2 ref=$3
  if test ! -d "$dir/.git"; then
    git init -q "$dir"
    git -C "$dir" remote add origin "$repo"
  fi
  git -C "$dir" remote set-url origin "$repo"
  if test "$(git -C "$dir" rev-parse -q --verify HEAD 2>/dev/null)" != "$ref"; then
    git -C "$dir" fetch -q --depth 1 origin "$ref"
    git -C "$dir" checkout -q --detach FETCH_HEAD
  fi
  echo "$dir at $(git -C "$dir" rev-parse HEAD)"
}

fetch_pin "$SRC_DIR/llvm-project" "$LLVM_REPO" "$LLVM_REF"
fetch_pin "$SRC_DIR/Enzyme" "$ENZYME_REPO" "$ENZYME_REF"
fetch_pin "$MITGCM_ROOT" "$MITGCM_REPO" "$MITGCM_REF"

"$BENCH_REPO/toolchain/fetch_netcdf.sh"

if test ! -x "$BENCH_VENV/bin/cmake"; then
  python3 -m venv "$BENCH_VENV"
  "$BENCH_VENV/bin/pip" install -q --upgrade pip
  "$BENCH_VENV/bin/pip" install -q "cmake<4" ninja lit
fi

if test $# -ge 1; then
  rm -rf "$TAPENADE_HOME"
  cp -r "$1" "$TAPENADE_HOME"
fi
test -x "$TAPENADE_HOME/bin/tapenade" ||
  echo "warning: no Tapenade at $TAPENADE_HOME (pass an unpacked directory)"

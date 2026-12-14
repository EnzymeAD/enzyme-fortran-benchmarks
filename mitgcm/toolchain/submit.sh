#!/bin/bash
# Submit the toolchain builds as Slurm jobs: LLVM first, Enzyme after it
# succeeds, and NetCDF for flang. An LLVM or NetCDF install
# that exists already is not rebuilt.
#
# Usage: submit.sh [--rebuild-llvm]

set -euo pipefail
. "$(dirname "$0")/env.sh"

mkdir -p "$BENCH_ROOT/logs"
export BENCH_REPO_DIR=$BENCH_REPO
slurm=$BENCH_REPO/toolchain/slurm
sbatch() { command sbatch --output="$BENCH_ROOT/logs/%x-%j.out" "$@"; }

dep=
if test ! -x "$LLVM_PREFIX/bin/flang" -o "${1:-}" = --rebuild-llvm; then
  llvm_job=$(sbatch --parsable --export=ALL "$slurm/build_llvm.sbatch")
  echo "LLVM build: job $llvm_job"
  dep="--dependency=afterok:$llvm_job"
else
  echo "LLVM install exists: $LLVM_PREFIX"
fi
enzyme_job=$(sbatch --parsable --export=ALL $dep "$slurm/build_enzyme.sbatch")
echo "Enzyme build: job $enzyme_job"

# NetCDF (needs the LLVM install)
if test ! -f "$NETCDF_PREFIX_FLANG/lib/libnetcdff.a"; then
  echo "NetCDF (flang) build: job $(sbatch --parsable --export=ALL $dep "$slurm/build_netcdf.sbatch" flang)"
fi
echo "logs: $BENCH_ROOT/logs"

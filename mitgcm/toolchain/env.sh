# Environment of the benchmark toolchain. Source it; do not execute it.
#   BENCH_ROOT         base directory of sources, builds and results (required)
#   BENCH_INSTALL      toolchain installs (default $BENCH_ROOT/install)
#   BENCH_MITGCM_ROOT  a pinned MITgcm tree (default $BENCH_ROOT/src/MITgcm)

if test -z "${BENCH_ROOT:-}"; then
  echo "toolchain/env.sh: set BENCH_ROOT (sources, builds and results go there)" >&2
  return 1 2>/dev/null || exit 1
fi
BENCH_REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
. "$BENCH_REPO/toolchain/toolchain.lock"

# BENCH_INSTALL: the toolchain installs (LLVM, Enzyme, Tapenade, NetCDF);
# another user can point it at an existing set (harness/taf_runs.sh)
BENCH_INSTALL=${BENCH_INSTALL:-$BENCH_ROOT/install}
export BENCH_ROOT BENCH_REPO BENCH_INSTALL
export SRC_DIR=$BENCH_ROOT/src
export BUILD_DIR=$BENCH_ROOT/build
export LLVM_PREFIX=$BENCH_INSTALL/llvm-${LLVM_REF:0:10}
export ENZYME_SRC=${ENZYME_SRC:-$SRC_DIR/Enzyme}
export ENZYME_PREFIX_BENCH=$BENCH_INSTALL/enzyme-${ENZYME_REF:0:10}-llvm-${LLVM_REF:0:10}
export TAPENADE_HOME=$BENCH_INSTALL/tapenade_$TAPENADE_VERSION
export MITGCM_ROOT=${BENCH_MITGCM_ROOT:-$SRC_DIR/MITgcm}
export BENCH_VENV=$BENCH_ROOT/venv
# NetCDF, built with flang
export NETCDF_TARBALLS=$SRC_DIR/tarballs
export NETCDF_PREFIX_FLANG=$BENCH_INSTALL/netcdf-$NETCDF_C_VERSION-flang-${LLVM_REF:0:10}

# cmake, ninja and lit come from the venv (toolchain/fetch.sh)
if test -d "$BENCH_VENV"; then PATH=$BENCH_VENV/bin:$PATH; fi
export PATH

# GCC from an environment module (GNU_MODULE, toolchain.lock): g++ for the
# LLVM build and the libstdc++ that the LLVM install needs at run time.
# Empty GNU_MODULE, or no module command: the GCC in PATH.
if test -n "${GNU_MODULE:-}" && command -v module >/dev/null 2>&1; then
  # Lmod reads unset variables
  _nounset=${-//[^u]/}; set +u
  # only this toolchain's modules: a login profile may load another
  # compiler (Lmod allows one) and its MPI and NetCDF
  module --force purge >/dev/null 2>&1 || true
  module load "$GNU_MODULE"
  if test -n "$_nounset"; then set -u; fi
  unset _nounset
fi

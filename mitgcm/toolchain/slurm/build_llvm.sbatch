#!/bin/bash -l
#SBATCH --job-name=build-llvm
#SBATCH --nodes=1
#SBATCH --exclusive
#
# Build LLVM (clang, mlir, flang with plugin support, lld, flang-rt) at the
# pinned commit. Recipe of EnzymeAD/MITgcm .github/workflows/enzyme.yml,
# without assertions (but with the dump() methods, which Enzyme links to). Submit with toolchain/submit.sh.

set -euo pipefail
. "$BENCH_REPO_DIR/toolchain/env.sh"

ncpu=${SLURM_CPUS_ON_NODE:-$(nproc)}
# The nodes have 62 GB and a tmpfs root: flang's largest files need several
# GB each, so do not compile on every core.
jobs=$(( ncpu > 20 ? 20 : ncpu ))
build=$BUILD_DIR/llvm-${LLVM_REF:0:10}

echo "node $(hostname), $ncpu cpus, $jobs compile jobs, $(g++ --version | head -n 1)"
date

cmake -S "$SRC_DIR/llvm-project/llvm" -B "$build" -GNinja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$LLVM_PREFIX" \
  -DCMAKE_C_COMPILER="$(command -v gcc)" -DCMAKE_CXX_COMPILER="$(command -v g++)" \
  -DLLVM_ENABLE_ASSERTIONS=OFF -DLLVM_ENABLE_DUMP=ON \
  -DLLVM_ENABLE_PROJECTS="clang;mlir;flang;lld" \
  -DLLVM_ENABLE_RUNTIMES="flang-rt" \
  -DLLVM_TARGETS_TO_BUILD=X86 \
  -DFLANG_PLUGIN_SUPPORT=ON \
  -DLLVM_INSTALL_UTILS=ON \
  -DLLVM_USE_LINKER=gold \
  -DLLVM_PARALLEL_COMPILE_JOBS="$jobs" -DLLVM_PARALLEL_LINK_JOBS=2 \
  -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF \
  -DCLANG_ENABLE_STATIC_ANALYZER=OFF \
  -DLLVM_OPTIMIZED_TABLEGEN=ON

# The nodes have no system libstdc++ headers, and the new clang++ selects the
# system GCC 11 by default: point it at the GCC of the module. The runtimes
# build (flang-rt) uses the clang++ of the build tree.
gcc_dir=$(dirname "$(gcc -print-libgcc-file-name)")
mkdir -p "$build/bin" "$LLVM_PREFIX/bin"
echo "--gcc-install-dir=$gcc_dir" > "$build/bin/clang++.cfg"
echo "--gcc-install-dir=$gcc_dir" > "$LLVM_PREFIX/bin/clang++.cfg"

ninja -C "$build" install

"$LLVM_PREFIX/bin/flang" --version
date

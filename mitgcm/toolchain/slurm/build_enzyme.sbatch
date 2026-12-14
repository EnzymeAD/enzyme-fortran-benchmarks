#!/bin/bash -l
#SBATCH --job-name=build-enzyme
#SBATCH --nodes=1
#SBATCH --exclusive
#
# Build Enzyme with its flang plugins against the pinned LLVM install, then
# run Enzyme's FIR type-annotation tests. Submit with toolchain/submit.sh.

set -euo pipefail
. "$BENCH_REPO_DIR/toolchain/env.sh"

build=$BUILD_DIR/enzyme-${ENZYME_REF:0:10}-llvm-${LLVM_REF:0:10}

echo "node $(hostname), $(nproc) cpus"
date

cmake -S "$ENZYME_SRC/enzyme" -B "$build" -GNinja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$ENZYME_PREFIX_BENCH" -DCMAKE_INSTALL_LIBDIR=lib \
  -DCMAKE_C_COMPILER="$(command -v gcc)" -DCMAKE_CXX_COMPILER="$(command -v g++)" \
  -DLLVM_DIR="$LLVM_PREFIX/lib/cmake/llvm" \
  -DClang_DIR="$LLVM_PREFIX/lib/cmake/clang" \
  -DFlang_DIR="$LLVM_PREFIX/lib/cmake/flang" \
  -DLLVM_EXTERNAL_LIT="$(command -v lit)" \
  -DCMAKE_Fortran_COMPILER="$LLVM_PREFIX/bin/flang" \
  -DENZYME_FLANG=ON -DENZYME_FORTRAN=ON \
  -DENZYME_MLIR=ON -DENZYME_FLANG_MLIR=ON
ninja -C "$build" install

ls "$ENZYME_PREFIX_BENCH"/lib/FlangEnzyme-*.cfg
ninja -C "$build" check-enzymemlir-fir
date

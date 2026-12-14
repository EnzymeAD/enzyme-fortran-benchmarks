#!/bin/bash -l
#SBATCH --job-name=build-netcdf
#SBATCH --nodes=1
#SBATCH --exclusive
#
# Build netcdf-c and netcdf-fortran from the pinned tarballs
# (toolchain/fetch_netcdf.sh) for one Fortran compiler:
#   sbatch --export=ALL,BENCH_REPO_DIR=$PWD toolchain/slurm/build_netcdf.sbatch flang
#
# MITgcm's pkg/mnc writes classic-format files through the Fortran 77
# interface (netcdf.inc), so netcdf-c is built classic-only: no HDF5, DAP,
# NCZarr or byte-range I/O, and no dependency besides libm. The libraries
# are static (and PIC): genmake2 finds them with "-lnetcdff -lnetcdf", and
# the MITgcm executables need no rpath or LD_LIBRARY_PATH at run time.

set -euo pipefail
. "$BENCH_REPO_DIR/toolchain/env.sh"

compiler=${1:?usage: build_netcdf.sbatch flang}
case $compiler in
  flang)    CC=$LLVM_PREFIX/bin/clang; FC=$LLVM_PREFIX/bin/flang; prefix=$NETCDF_PREFIX_FLANG ;;
  *) echo "unknown compiler $compiler" >&2; exit 2 ;;
esac

ncpu=${SLURM_CPUS_ON_NODE:-$(nproc)}
build=$BUILD_DIR/$(basename "$prefix")

echo "node $(hostname), $ncpu cpus"
echo "CC $($CC --version | head -n 1)"
echo "FC $($FC --version | head -n 1)"
echo "netcdf-c $NETCDF_C_VERSION, netcdf-fortran $NETCDF_FORTRAN_VERSION -> $prefix"
date

rm -rf "$build" "$prefix"
mkdir -p "$build"
for name in m4-$M4_VERSION netcdf-c-$NETCDF_C_VERSION netcdf-fortran-$NETCDF_FORTRAN_VERSION; do
  tar -xzf "$NETCDF_TARBALLS/$name.tar.gz" -C "$build"
done

# netcdf-c's configure wants m4, which the compute nodes do not have: a
# build-time tool, kept in the build directory
cd "$build/m4-$M4_VERSION"
./configure --prefix="$build/tools" CC="$(command -v gcc)" > configure.log 2>&1
make -j"$ncpu" > make.log 2>&1
make install > install.log 2>&1
PATH=$build/tools/bin:$PATH
m4 --version | head -n 1

cd "$build/netcdf-c-$NETCDF_C_VERSION"
./configure --prefix="$prefix" --libdir="$prefix/lib" \
  --disable-shared --enable-static --with-pic \
  --disable-hdf5 --disable-dap --disable-nczarr --disable-byterange \
  --disable-libxml2 --disable-plugins \
  CC="$CC" CFLAGS="-O2"
make -j"$ncpu"
make -j"$ncpu" check
make install
cat "$prefix/lib/libnetcdf.settings"

libs=$("$prefix/bin/nc-config" --libs --static)
echo "nc-config --libs --static: $libs"

cd "$build/netcdf-fortran-$NETCDF_FORTRAN_VERSION"
./configure --prefix="$prefix" --libdir="$prefix/lib" \
  --disable-shared --enable-static --with-pic \
  CC="$CC" CFLAGS="-O2" FC="$FC" F77="$FC" FCFLAGS="-O2 -fPIC" FFLAGS="-O2 -fPIC" \
  CPPFLAGS="-I$prefix/include" LDFLAGS="-L$prefix/lib" LIBS="$libs"
make -j"$ncpu"
make -j"$ncpu" check
make install

ls -l "$prefix/include" "$prefix/lib"
"$prefix/bin/nf-config" --all
date

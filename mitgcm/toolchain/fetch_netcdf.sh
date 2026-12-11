#!/bin/bash
# Fetch the pinned NetCDF release tarballs (netcdf-c, netcdf-fortran, and GNU
# m4, which the netcdf-c build needs and the compute nodes lack) and
# check them against the SHA-256 sums in toolchain.lock. Light work: runs on
# the login node. The build is a Slurm job (slurm/build_netcdf.sbatch).
#
# Usage: fetch_netcdf.sh

set -euo pipefail
. "$(dirname "$0")/env.sh"

mkdir -p "$NETCDF_TARBALLS"

# fetch_tarball NAME URL SHA256: download URL to $NETCDF_TARBALLS/NAME.tar.gz
fetch_tarball() {
  local name=$1 url=$2 sha=$3
  local file=$NETCDF_TARBALLS/$name.tar.gz
  if test ! -f "$file"; then
    curl -fsSL -o "$file.part" "$url"
    mv "$file.part" "$file"
  fi
  echo "$sha  $file" | sha256sum -c -
}

fetch_tarball "netcdf-c-$NETCDF_C_VERSION" \
  "https://downloads.unidata.ucar.edu/netcdf-c/$NETCDF_C_VERSION/netcdf-c-$NETCDF_C_VERSION.tar.gz" \
  "$NETCDF_C_SHA256"
fetch_tarball "netcdf-fortran-$NETCDF_FORTRAN_VERSION" \
  "https://github.com/Unidata/netcdf-fortran/archive/refs/tags/v$NETCDF_FORTRAN_VERSION.tar.gz" \
  "$NETCDF_FORTRAN_SHA256"
fetch_tarball "m4-$M4_VERSION" "https://ftp.gnu.org/gnu/m4/m4-$M4_VERSION.tar.gz" "$M4_SHA256"

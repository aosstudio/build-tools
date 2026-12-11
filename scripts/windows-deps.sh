#!/usr/bin/env bash
set -euo pipefail

work=$1
cache=$2
licenses=$3
jobs=$4
cc=$5
cxx=$6
prefix=$(cygpath -am "$work/deps")

for archive in zlib-1.4 libpng-1.6.59; do
    tar -xf "$cache/$archive.tar.gz" -C "$work"
done
tar -xf "$cache/libexpat-R_2_11_0.tar.gz" -C "$work" libexpat-R_2_11_0/expat

build() {
    local name=$1 source=$2
    shift 2
    cmake -S "$source" -B "$work/deps-build/$name" -G Ninja \
        "-DCMAKE_C_COMPILER:FILEPATH=$cc" "-DCMAKE_CXX_COMPILER:FILEPATH=$cxx" \
        "-DCMAKE_INSTALL_PREFIX=$prefix" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF "$@"
    cmake --build "$work/deps-build/$name" --parallel "$jobs"
    cmake --install "$work/deps-build/$name"
}

build zlib "$work/zlib-1.4" -DZLIB_BUILD_SHARED=OFF -DZLIB_BUILD_TESTING=OFF
build expat "$work/libexpat-R_2_11_0/expat" \
    -DEXPAT_SHARED_LIBS=OFF -DEXPAT_BUILD_TESTS=OFF -DEXPAT_BUILD_TOOLS=OFF -DEXPAT_BUILD_EXAMPLES=OFF
build png "$work/libpng-1.6.59" -DPNG_SHARED=OFF -DPNG_TESTS=OFF -DPNG_TOOLS=OFF \
    "-DZLIB_LIBRARY=$prefix/lib/libzs.a" "-DZLIB_INCLUDE_DIR=$prefix/include"

install -m 0644 "$work/zlib-1.4/LICENSE" "$licenses/zlib"
install -m 0644 "$work/libexpat-R_2_11_0/expat/COPYING" "$licenses/libexpat"
install -m 0644 "$work/libpng-1.6.59/LICENSE" "$licenses/libpng"

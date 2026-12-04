#!/bin/sh
set -eu

apk add --no-cache alsa-lib bash binutils bison bison-doc bsd-compat-headers build-base ca-certificates clang21 \
    cmake coreutils curl expat-dev expat-static file findmnt flex flex-doc freetype llvm21 \
    libc++-dev libc++-static libpng-dev libpng-static linux-headers llvm-libunwind-dev \
    llvm-libunwind-static ninja patch python3 tar unzip util-linux-misc zlib-dev zlib-static

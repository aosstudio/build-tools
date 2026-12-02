#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' 'deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] https://deb.debian.org/debian trixie-backports main' \
    > /etc/apt/sources.list.d/aosstudio-backports.list
apt-get update
apt-get install --yes --no-install-recommends \
    build-essential clang-21/trixie-backports llvm-21/trixie-backports cmake \
    libc++-22-dev libc++abi-22-dev libunwind-22-dev libexpat1-dev \
    bison flex libpng-dev ninja-build patch zlib1g-dev

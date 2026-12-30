#!/bin/bash
set -euo pipefail

SRC=$GITHUB_WORKSPACE
P=/build

sudo mkdir -p "$P"
sudo chown "$(id -u):$(id -g)" "$P"
mkdir -p "$P/scratch"

cd "$SRC"
./autogen.sh

cd "$P/scratch"
"$SRC/configure" --prefix="$P/install" \
    --with-mountutildir="$P/install/sbin" --with-initdir="$P/install/etc" \
    --localstatedir=/var --enable-debug --enable-gnfs --silent
# Will fix warnings and add -Werror in a separate PR
sudo make -j"$(nproc)" install CFLAGS="-g -Wall -Wno-cpp"

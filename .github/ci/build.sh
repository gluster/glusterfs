#!/bin/bash
set -euo pipefail

SRC=$GITHUB_WORKSPACE
P=/build

sudo mkdir -p "$P"
sudo chown "$(id -u):$(id -g)" "$P"

cd "$SRC"
./autogen.sh

./configure --prefix="$P/install" \
    --with-mountutildir="$P/install/sbin" --with-initdir="$P/install/etc" \
    --localstatedir=/var --enable-debug --enable-gnfs --silent
# Will fix warnings and add -Werror in a separate PR
sudo make -j"$(nproc)" install CFLAGS="-g -Wall -Wno-cpp"

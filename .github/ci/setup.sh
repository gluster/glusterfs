#!/bin/bash
set -euo pipefail

sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    autoconf automake bison build-essential ca-certificates clang-format dbench flex git \
    libacl1-dev libaio-dev libattr1-dev libcurl4-openssl-dev libfuse-dev \
    libgoogle-perftools-dev libltdl-dev libncurses-dev libreadline-dev \
    libssl-dev libtirpc-dev libtool liburcu-dev liburing-dev libxml2-dev \
    libxxhash-dev libyajl-dev pkg-config python3 python3-dev \
    python3-setuptools rpcsvc-proto uuid-dev zlib1g-dev

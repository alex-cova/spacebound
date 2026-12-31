#!/bin/sh
# Installs the LLVM 22 that spacebound links from apt.llvm.org, on Ubuntu 24.04,
# as root. Used by CI and by the image of scripts/linux-check.sh.
set -eu
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ca-certificates curl
curl -fsSL https://apt.llvm.org/llvm-snapshot.gpg.key -o /etc/apt/trusted.gpg.d/apt.llvm.org.asc
echo "deb http://apt.llvm.org/noble/ llvm-toolchain-noble-22 main" > /etc/apt/sources.list.d/llvm-22.list
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends llvm-22-dev libzstd-dev zlib1g-dev
rm -rf /var/lib/apt/lists/*

#!/usr/bin/env bash
# Builds the static LLVM libraries that spacebound links, for the oldest macOS
# that it supports. Homebrew's are built for the macOS of the machine that
# installed them: good enough to develop with, but a compiler linked with them
# may not run on an older macOS.
#
#   scripts/build-llvm.sh <prefix> [arm64|x86_64]
#   SPACEBOUND_LLVM_PREFIX=<prefix> swift build -c release
#
# Needs CMake, Python 3 and about 3 GB in TMPDIR, and takes a while.
set -euo pipefail

VERSION=22.1.8
SHA256=922f1817a0df7b1489272d18134ee0087a8b068828f87ac63b9861b1a9965888
DEPLOYMENT_TARGET=26.0

[ $# -ge 1 ] || { sed -n '2,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 2; }
mkdir -p "$1"
prefix=$(cd "$1" && pwd)
arch=${2:-$(uname -m)}

work=$(mktemp -d "${TMPDIR:-/tmp}/spacebound-llvm.XXXXXX")
trap 'rm -rf "$work"' EXIT
archive=llvm-project-$VERSION.src.tar.xz
curl -fsSL -o "$work/$archive" \
  "https://github.com/llvm/llvm-project/releases/download/llvmorg-$VERSION/$archive"
echo "$SHA256  $work/$archive" | shasum -a 256 -c -
mkdir "$work/source"
tar -xJf "$work/$archive" -C "$work/source" --strip-components=1

generator=()
if command -v ninja >/dev/null; then generator=(-G Ninja); fi
cmake -S "$work/source/llvm" -B "$work/build" ${generator[@]+"${generator[@]}"} \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$prefix" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=$DEPLOYMENT_TARGET \
  -DCMAKE_OSX_ARCHITECTURES="$arch" \
  -DLLVM_HOST_TRIPLE="$arch-apple-macosx$DEPLOYMENT_TARGET" \
  -DLLVM_TARGETS_TO_BUILD="AArch64;X86" \
  -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_LIBXML2=OFF \
  -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_ASSERTIONS=OFF -DLLVM_ENABLE_RTTI=OFF \
  -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF \
  -DLLVM_INCLUDE_DOCS=OFF
# The libraries first: building them generates headers, which are only
# installed if they are there by then.
for target in install-llvm-libraries install-llvm-headers; do
  cmake --build "$work/build" --parallel "$(sysctl -n hw.ncpu)" --target $target
done
cp "$work/source/llvm/LICENSE.TXT" "$prefix/LICENSE.TXT"
echo "built LLVM $VERSION for macOS $DEPLOYMENT_TARGET ($arch) in $prefix"

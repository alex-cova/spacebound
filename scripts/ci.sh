#!/usr/bin/env bash
# Linux CI entry point (milestone 1): debug assertions off, release parity on.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
swift test
.build/release/spacebound version

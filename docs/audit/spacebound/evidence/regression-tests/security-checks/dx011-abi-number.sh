#!/bin/bash
# DX-011: the runtime ABI number that documents state.
NAME=dx011; . "$(dirname "$0")/env.sh"
REPO="${REPO:-/var/tmp/sb-audit2/base}"
"$SB" version | grep ABI
grep -noE 'current runtime ABI \([0-9]+|currently \*\*[0-9]+\*\*' "$REPO/README.md" | sed 's/^/README.md:/'
grep -noE 'current ABI is \*\*[0-9]+\*\*' "$REPO/docs/beta-subset-v12.md" | sed 's/^/docs\/beta-subset-v12.md:/'

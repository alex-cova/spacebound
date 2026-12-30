#!/bin/bash
# FFI contract: the runtime functions that code generation declares, against
# their C definitions. REPO is the audited tree.
NAME=safety-ffi; . "$(dirname "$0")/env.sh"
REPO="${REPO:-/var/tmp/sb-audit2/base}"
limit 600 clang -S -emit-llvm -O0 -w "$REPO/runtime/spacebound_runtime.c" -o runtime.ll || exit 1
python3 "$HERE/ffi_signatures.py" "$REPO" runtime.ll
echo "declarations built by interpolation, not compared: $(grep -h '"declare [^"]*\\(' "$REPO"/Sources/Codegen/*.swift | wc -l | tr -d ' ')"

#!/bin/sh
# Transparent Clang wrapper used only to keep the LLVM IR that Spacebound writes
# to its temporary build directory (which the driver deletes after a successful
# build). Pass it with `spacebound build --clang <this script>`.
# When SB_IR_CAPTURE is set to a directory, every *.ll argument is copied there
# before the real Clang runs. Nothing else changes.
if [ -n "$SB_IR_CAPTURE" ]; then
    mkdir -p "$SB_IR_CAPTURE"
    for a in "$@"; do
        case "$a" in
            *.ll) [ -f "$a" ] && cp "$a" "$SB_IR_CAPTURE/" ;;
        esac
    done
fi
exec /usr/bin/clang "$@"

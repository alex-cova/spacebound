#!/bin/bash
# Where does the LC_UUID difference between two identical builds come from?
# Relink the objects of one kept temp dir (from a failed link) by hand.
# Usage: uuid-experiment.sh <kept spacebound-build-* dir>
source "$(dirname "$0")/env.sh"
set -u
T="$1"
X="$W/uuidexp"; rm -rf "$X"; mkdir -p "$X/copy"
LOG="$RAW/uuid-experiment.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }
flags=(-Wl,-dead_strip -Wl,-no_exported_symbols -Wl,-x -lcompression)
objs() { ls "$1"/*.o | grep -v -E '_launcher|spacebound_runtime'; echo "$1/spacebound_runtime.o"; echo "$1/_launcher.o"; }
uuid() { dwarfdump --uuid "$1" | awk '{print $2}'; }
link() { local dir="$1" out="$2"; shift 2; "$@" /usr/bin/clang $(objs "$dir") "${flags[@]}" -o "$out"; }
link "$T" "$X/l1" env;                       link "$T" "$X/l2" env
say "same objects, same path, linked twice:     $(uuid "$X/l1") $(uuid "$X/l2")"
touch "$T"/*.o;                              link "$T" "$X/l3" env
say "after touching the objects (new mtime):    $(uuid "$X/l3")"
cp -p "$T"/*.o "$X/copy/";                   link "$X/copy" "$X/l4" env
say "same objects copied to another directory:  $(uuid "$X/l4")"
link "$T" "$X/l5" env ZERO_AR_DATE=1;        touch "$T"/*.o; link "$T" "$X/l6" env ZERO_AR_DATE=1
say "ZERO_AR_DATE=1, before/after touch:        $(uuid "$X/l5") $(uuid "$X/l6")"
link "$X/copy" "$X/l7" env ZERO_AR_DATE=1
say "ZERO_AR_DATE=1, other directory:           $(uuid "$X/l7")"
say "debug map (N_OSO) entries in output:       $(nm -ap "$X/l1" 2>/dev/null | grep -c ' OSO ')"
link "$T" "$X/same" env; a=$(uuid "$X/same"); mv "$X/same" "$X/same.1"; link "$T" "$X/same" env
say "same objects, same output path, twice:     $a $(uuid "$X/same")"
link "$T" "$X/repro" env ZERO_AR_DATE=1; a=$(uuid "$X/repro"); mv "$X/repro" "$X/repro.1"; link "$T" "$X/repro" env ZERO_AR_DATE=1
say "ZERO_AR_DATE=1, same output path, twice:   $a $(uuid "$X/repro")  cmp: $(cmp -s "$X/repro" "$X/repro.1" && echo identical || echo differ)"
mkdir -p "$X/d1" "$X/d2"
link "$T" "$X/d1/app" env; link "$T" "$X/d2/app" env
say "same basename, different directories:      $(uuid "$X/d1/app") $(uuid "$X/d2/app")"

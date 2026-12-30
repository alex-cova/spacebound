#!/usr/bin/env bash
# The compile-time benchmark matrix of the audit. Runs every case
# one after another (never in parallel) so timings are not perturbed by the
# harness itself. Results: $RESULTS/runs.jsonl (one JSON object per build).
#
#   run-matrix.sh <spacebound> <JDK 21 home> <results-dir> [phase...]
#
# WORK (default /var/tmp/sb-audit2/bench-work) holds the generated workloads.
# Phases: small medium large kinds profiles jobs huge   (default: all of them)
set -u
SB=${1:?spacebound}; J=${2:?jdk}; R=${3:?results}; shift 3
PHASES=${*:-small medium large kinds profiles jobs huge}
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-/var/tmp/sb-audit2/bench-work}
B="python3 $HERE/bench.py --sb $SB --jdk $J --results $R --work $WORK"
mkdir -p "$R"
EDITS=edit:body,edit:private,edit:classimpl,edit:api,edit:constant,edit:clinit,edit:superclass,edit:interface
log() { echo "[$(date +%H:%M:%S) load $(sysctl -n vm.loadavg | awk '{print $2}')] $*" | tee -a "$R/matrix.log"; }
for phase in $PHASES; do
  case $phase in
    small)
      log "hello"; $B workload hello --n 1 --reps 20 --scenarios cold,nocache,nochange,altout --app-reps 20
      log "hello --no-default-jdk"; $B workload hello --n 1 --reps 10 --scenarios cold,nochange,altout --extra="--no-default-jdk" --app-reps 20
      log "classes 10"; $B workload classes --n 10 --reps 20 --scenarios cold,nocache,nochange,altout,$EDITS
      log "classes 100"; $B workload classes --n 100 --reps 20 --scenarios cold,nocache,nochange,altout,$EDITS --sample-temp
      ;;
    medium)
      log "classes 1000"; $B workload classes --n 1000 --reps 5 --scenarios cold,nocache,nochange,altout,$EDITS --sample-temp
      ;;
    large)
      log "classes 10000"; $B workload classes --n 10000 --reps 3 --scenarios cold,nochange,altout,edit:body,edit:api,edit:superclass --sample-temp
      log "classes 10000 nocache"; $B workload classes --n 10000 --reps 3 --scenarios nocache
      ;;
    kinds)
      for spec in "methods 100" "cfg 50" "strings 200" "inherit 25" "iface 500" "lambda 200" "reflect 100" "deps 20" "biglib 5000"; do
        set -- $spec
        # Classes named by computed strings need reflection metadata.
        extra=; [ "$1" = reflect ] && extra=--reflection=app
        log "$1 $2"; $B workload "$1" --n "$2" --reps 3 --scenarios cold,nochange,altout ${extra:+--extra=$extra}
      done
      log "classes 10000 reachable 0.1"; $B workload classes --n 10000 --reachable 0.1 --reps 3 --scenarios cold,nochange
      log "classes 10000 jar"; $B workload classes --n 10000 --packaging jar --reps 3 --scenarios cold,nochange,altout
      ;;
    profiles)
      for n in 100 1000 10000; do
        for p in --dev --release; do
          log "classes $n $p"; $B workload classes --n $n --reps 3 --scenarios cold,altout,edit:body --extra="$p"
        done
      done
      log "hello --release"; $B workload hello --n 1 --reps 5 --scenarios cold,altout --extra="--release" --app-reps 20
      log "classes 1000 --java-ir --release"; $B workload classes --n 1000 --reps 3 --scenarios cold --extra="--java-ir --release"
      ;;
    jobs)
      for j in 1 2 4 8 12 18; do
        log "classes 10000 -j $j"; $B workload classes --n 10000 --reps 1 --scenarios nocache --extra="-j $j"
      done
      for j in 1 2 4 8 18; do
        log "classes 1000 -j $j"; $B workload classes --n 1000 --reps 3 --scenarios nocache --extra="-j $j"
      done
      ;;
    profiles-rerun)
      log "hello --no-default-jdk"; $B workload hello --n 1 --reps 10 --scenarios cold,nochange,altout --extra="--no-default-jdk" --app-reps 20
      for n in 100 1000 10000; do
        for p in --dev --release; do
          log "classes $n $p"; $B workload classes --n $n --reps 3 --scenarios cold,altout,edit:body --extra="$p"
        done
      done
      log "hello --release"; $B workload hello --n 1 --reps 5 --scenarios cold,altout --extra="--release" --app-reps 20
      ;;
    huge)
      log "classes 50000"; $B workload classes --n 50000 --reps 1 --scenarios cold,nochange,altout,edit:body
      ;;
  esac
done
log "matrix done"
# Note: bench.py takes --extra=VALUE; a bare `--extra --dev` is read by argparse
# as a missing value. The 2026-12-29 first run lost the profile rows to that and
# re-ran them with phase "profiles-rerun" below.

#!/bin/zsh
# Reproduces every measurement of the runtime/GC audit (NOTES.md).
# Run build-all.sh first. Raw outputs go to $R (default: ./raw next to this script).
# The machine is shared with other audit jobs: timings carry noise, so most
# cases are repeated and summarized as median/min/max by rep.py.
set -u
B=${0:A:h}
S=${S:-/tmp/sb-audit/runtime}
R=${R:-$B/raw}
JAVA=${JAVA:-/Users/alex/.sdkman/candidates/java/21.0.11-oracle/bin/java}
RUNNER=$S/bin/runner
REP=(python3 $B/rep.py)
mkdir -p $R $S/bin
[ -x $RUNNER ] || clang -O2 -o $RUNNER $B/runner.c
SECTIONS=${SECTIONS:-"machine startup alloc liveset calls exceptions threadalloc threadoverhead headersize monitors strings stackdepth"}
# Peak RSS in the raw files: -l on macOS, GNU time -v on Linux (summarize.py reads both).
if [[ $(uname -s) == Darwin ]]; then TIME_RSS=(/usr/bin/time -l); else TIME_RSS=(/usr/bin/time -v); fi
load() { echo "# $(date '+%H:%M:%S') $(uptime | sed 's/.*load/load/')" >> $R/load.txt; }

for section in ${=SECTIONS}; do
load
case $section in
machine)
    { date; uname -a; sysctl -n machdep.cpu.brand_string hw.ncpu hw.memsize; sw_vers; uptime; $JAVA -version 2>&1; } > $R/machine.txt
    ;;
startup)
    for b in hello-O0 hello-O2 hello-nojdk startupmix-O0 startupmix-O2; do
        $RUNNER 5 $S/out/$b > /dev/null
        $RUNNER 50 $S/out/$b > $R/startup-$b.txt
    done
    $RUNNER 3 $JAVA -Xshare:auto -cp $S/classes/hello Hello > /dev/null
    $RUNNER 30 $JAVA -Xshare:auto -cp $S/classes/hello Hello > $R/startup-java-hello.txt
    $RUNNER 30 $JAVA -Xshare:auto -cp $S/classes/startupmix StartupMix > $R/startup-java-startupmix.txt
    ;;
alloc)
    rm -f $R/alloc.txt
    for o in O2 O0; do
        for m in escape16 escape24 escape24c local; do
            $REP 20 alloc-$o-$m $R/alloc.txt $S/out/allocloop-$o 100000000 $m
        done
    done
    for m in escape16 escape24 escape24c local; do
        $REP 10 alloc-java-$m $R/alloc.txt $JAVA -cp $S/classes/allocloop AllocLoop 100000000 $m
    done
    for o in O0 O2; do
        for m in escape16 escape24 local; do
            SPACEBOUND_GC_LOG=1 $S/out/allocloop-$o 100000000 $m > $R/gclog-alloc-$o-$m.out 2> $R/gclog-alloc-$o-$m.txt
        done
    done
    $JAVA -Xlog:gc -cp $S/classes/allocloop AllocLoop 100000000 escape16 > $R/gclog-alloc-java-escape16.txt 2>&1
    ;;
liveset)
    for o in O2 O0; do
        for i in 1 2 3 4 5; do
            SPACEBOUND_GC_LOG=1 $TIME_RSS $S/out/liveset-$o 1000000 100000000 > $R/liveset-$o-run$i.out 2> $R/liveset-$o-run$i.err
        done
    done
    for i in 1 2 3; do
        $TIME_RSS $JAVA -Xlog:gc -cp $S/classes/liveset LiveSet 1000000 100000000 > $R/liveset-java-run$i.out 2> $R/liveset-java-run$i.err
    done
    # Same with collection off: the mutator cost alone, and the memory it takes.
    SPACEBOUND_GC=0 $TIME_RSS $S/out/liveset-O2 1000000 100000000 > $R/liveset-O2-nogc.out 2> $R/liveset-O2-nogc.err
    ;;
calls)
    rm -f $R/calls.txt
    $REP 20 calls-O2 $R/calls.txt $S/out/calls-O2 50000000
    $REP 10 calls-O0 $R/calls.txt $S/out/calls-O0 50000000
    $REP 10 calls-java $R/calls.txt $JAVA -cp $S/classes/calls Calls 50000000
    ;;
exceptions)
    rm -f $R/exceptions.txt
    $REP 20 exc-O2 $R/exceptions.txt $S/out/exceptions-O2 100000
    $REP 10 exc-O0 $R/exceptions.txt $S/out/exceptions-O0 100000
    $REP 10 exc-java $R/exceptions.txt $JAVA -cp $S/classes/exceptions Exceptions 100000
    ;;
threadalloc)
    rm -f $R/threadalloc.txt
    for t in 1 2 4 8; do $REP 10 talloc-O2 $R/threadalloc.txt $S/out/threadalloc-O2 $t 25000000; done
    for t in 1 2 4 8; do $REP 5 talloc-O0 $R/threadalloc.txt $S/out/threadalloc-O0 $t 25000000; done
    for t in 1 2 4 8; do $REP 5 talloc-java $R/threadalloc.txt $JAVA -cp $S/classes/threadalloc ThreadAlloc $t 25000000; done
    for t in 1 8; do
        SPACEBOUND_GC_LOG=1 $S/out/threadalloc-O2 $t 25000000 > $R/gclog-threadalloc-O2-t$t.out 2> $R/gclog-threadalloc-O2-t$t.txt
    done
    ;;
threadoverhead)
    rm -f $R/threadoverhead.txt
    for n in 0 100 1000; do
        $RUNNER 20 $S/out/threadoverhead-O2 $n > $R/threadoverhead-rss-O2-n$n.txt
        $REP 10 tover-O2 $R/threadoverhead.txt $S/out/threadoverhead-O2 $n
        $RUNNER 10 $JAVA -cp $S/classes/threadoverhead ThreadOverhead $n > $R/threadoverhead-rss-java-n$n.txt
        $REP 5 tover-java $R/threadoverhead.txt $JAVA -cp $S/classes/threadoverhead ThreadOverhead $n
    done
    ;;
headersize)
    $S/out/headersize-O0 1000000 > $R/headersize-O0.txt
    $S/out/headersize-O2 1000000 > $R/headersize-O2.txt
    $JAVA -XX:+UseSerialGC -Xms2g -Xmx2g -cp $S/classes/headersize HeaderSize 1000000 > $R/headersize-java-serial.txt
    ;;
monitors)
    rm -f $R/monitors.txt
    $REP 10 mon-O2 $R/monitors.txt $S/out/monitors-O2 5000000 8 1000000
    $REP 5 mon-O0 $R/monitors.txt $S/out/monitors-O0 5000000 8 1000000
    $REP 5 mon-java $R/monitors.txt $JAVA -cp $S/classes/monitors Monitors 5000000 8 1000000
    # Memory of 1M monitors that stay in the table while their objects live.
    $RUNNER 5 $S/out/monitors-O2 1 1 1000000 > $R/monitors-rss-O2-distinct1M.txt
    $RUNNER 5 $S/out/monitors-O2 1 1 1000000 nolock > $R/monitors-rss-O2-distinct1M-nolock.txt
    $RUNNER 5 $JAVA -cp $S/classes/monitors Monitors 1 1 1000000 > $R/monitors-rss-java-distinct1M.txt
    $RUNNER 5 $JAVA -cp $S/classes/monitors Monitors 1 1 1000000 nolock > $R/monitors-rss-java-distinct1M-nolock.txt
    ;;
strings)
    rm -f $R/strings.txt
    $REP 20 str-O2 $R/strings.txt $S/out/stringops-O2 20000
    $REP 10 str-O0 $R/strings.txt $S/out/stringops-O0 20000
    $REP 10 str-java $R/strings.txt $JAVA -cp $S/classes/stringops StringOps 20000
    ;;
stackdepth)
    { echo "# -O0"; $S/out/stackdepth-O0; echo "# -O2"; $S/out/stackdepth-O2; } > $R/stackdepth-native.txt 2>&1
    $JAVA -cp $S/classes/stackdepth StackDepth > $R/stackdepth-java.txt 2>&1
    ;;
esac
done
load

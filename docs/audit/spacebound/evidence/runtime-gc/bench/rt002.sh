#!/bin/zsh
# RT-002: the default profile (-O0 modules) with the runtime at -O0, as
# before the fix, and at -O2, as after it. Builds LiveSet, Monitors and
# StringOps with two compilers into private caches, then runs each the way
# run-all.sh does. Also times a cold build of Hello, whose cost now includes
# one -O2 compile of the runtime.
#
# Usage: rt002.sh <spacebound without the fix> <spacebound with the fix> [JAVA_HOME]
set -eu
zmodload zsh/datetime
B=${0:A:h}
OLD=${1:?usage: rt002.sh <old spacebound> <new spacebound> [JAVA_HOME]}
NEW=${2:?usage: rt002.sh <old spacebound> <new spacebound> [JAVA_HOME]}
export JAVA_HOME=${3:-/Users/alex/.sdkman/candidates/java/21.0.11-oracle}
export PATH=$JAVA_HOME/bin:$PATH
S=$(mktemp -d ${TMPDIR:-/tmp}/sb-rt002.XXXXXX)
trap 'rm -rf $S' EXIT
REP=(python3 $B/rep.py)
for main in Hello LiveSet Monitors StringOps; do
    mkdir -p $S/classes/${(L)main}
    javac --release 21 -d $S/classes/${(L)main} $B/$main.java
done
for name in old new; do
    sb=${(P)${(U)name}}
    for main in LiveSet Monitors StringOps; do
        $sb build $S/classes/${(L)main} --main-class $main -o $S/${(L)main}-$name -j 4 --cache-dir $S/cache-$name >/dev/null
    done
    # A cold cache: the runtime is compiled, at -O0 by the old compiler and at -O2 by the new one.
    for i in 1 2 3; do
        rm -rf $S/cold
        start=$EPOCHREALTIME
        $sb build $S/classes/hello --main-class Hello -o $S/hello-$name -j 4 --cache-dir $S/cold >/dev/null
        echo "cold-hello-$name run$i $(( EPOCHREALTIME - start )) s"
    done
done
for name in old new; do
    for i in 1 2 3; do
        SPACEBOUND_GC_LOG=1 $S/liveset-$name 1000000 100000000 > /dev/null 2> $S/liveset-$name-$i.err
        python3 - $S/liveset-$name-$i.err $name $i <<'EOF'
import re, statistics, sys
text = open(sys.argv[1]).read()
young = [float(m) for m in re.findall(r'young[^\n]*?([0-9.]+) ?ms', text)]
full = [float(m) for m in re.findall(r'full[^\n]*?([0-9.]+) ?ms', text)]
print(f"liveset-{sys.argv[2]} run{sys.argv[3]} young n={len(young)} median={statistics.median(young) if young else 'na'} ms"
      f" full n={len(full)} median={statistics.median(full) if full else 'na'} ms")
EOF
    done
    $REP 5 mon-$name $S/rep.txt $S/monitors-$name 5000000 8 1000000
    $REP 10 str-$name $S/rep.txt $S/stringops-$name 20000
done

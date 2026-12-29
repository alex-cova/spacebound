#!/bin/zsh
# Builds every benchmark of the runtime/GC audit at the default profile (-O0)
# and with --release (-O2). Scratch goes to $S (default /tmp/sb-audit/runtime);
# the cache is a private directory under it, never ~/Library/Caches/spacebound.
set -eu
B=${0:A:h}
S=${S:-/tmp/sb-audit/runtime}
SB=${SB:-/tmp/sb-audit/build-release/release/spacebound}
export JAVA_HOME=${SB_JAVA_HOME:-/Users/alex/.sdkman/candidates/java/21.0.11-oracle}
export PATH=$JAVA_HOME/bin:$PATH
mkdir -p $S/classes $S/out $S/stats $S/ir $S/cache
for main in Hello AllocLoop LiveSet Calls Exceptions ThreadAlloc ThreadOverhead HeaderSize Monitors StringOps StackDepth StartupMix; do
    lower=${(L)main}
    mkdir -p $S/classes/$lower
    javac --release 21 -d $S/classes/$lower $B/$main.java
    # Default profile (-O0, stack allocation on). The wrapper keeps the IR.
    SB_IR_CAPTURE=$S/ir/$lower-O0 $SB build $S/classes/$lower --main-class $main -o $S/out/$lower-O0 -j 4 \
        --cache-dir $S/cache --clang $B/clang-capture.sh --stats-json $S/stats/$lower-O0.json
    # Release profile (-O2).
    SB_IR_CAPTURE=$S/ir/$lower-O2 $SB build $S/classes/$lower --main-class $main -o $S/out/$lower-O2 --release -j 4 \
        --cache-dir $S/cache --clang $B/clang-capture.sh --stats-json $S/stats/$lower-O2.json
done
# Hello without the on-demand JDK slice.
$SB build $S/classes/hello --main-class Hello -o $S/out/hello-nojdk --no-default-jdk -j 4 \
    --cache-dir $S/cache --stats-json $S/stats/hello-nojdk.json
# A realistic fixture, built only for its stack-allocation statistics (not run).
REPO=${REPO:-/Users/alex/Developer/spacebound}
mkdir -p $S/classes/langcore
javac --release 21 -d $S/classes/langcore $REPO/fixtures/core/src/LangCore.java
$SB build $S/classes/langcore --main-class LangCore -o $S/out/langcore-O0 -j 4 --cache-dir $S/cache \
    --stats-json $S/stats/langcore-O0.json
$SB build $S/classes/langcore --main-class LangCore -o $S/out/langcore-dev -j 4 --dev --cache-dir $S/cache \
    --stats-json $S/stats/langcore-dev.json

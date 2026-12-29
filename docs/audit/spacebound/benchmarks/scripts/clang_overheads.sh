#!/usr/bin/env bash
# Decompose the backend cost of Spacebound's captured IR modules.
#   clang_overheads.sh <ll-dir> <work-dir> [jobs]
# Prints CPU seconds (user+sys, whole process tree) and wall seconds for:
#   A. per-file fixed cost: 64 tiny modules, one clang driver each vs one driver for all
#   B. Apple clang -O0 on all modules in batches of 64 (what Spacebound does)
#   C. Homebrew LLVM: llvm-as (text parse only), llc -O0 on bitcode, llc -O0 on text
#   D. modules merged 64 at a time with llvm-link, then one clang -O0 per merged module
# LLVM tools are Homebrew LLVM 22 (Apple clang 21 is a different LLVM); use
# them for proportions, not absolute numbers.
set -u
LL=${1:?ll-dir}; W=${2:?work}; JOBS=${3:-18}
L=/opt/homebrew/opt/llvm@22/bin
TRIPLE=arm64-apple-darwin27.3.0
rm -rf "$W"; mkdir -p "$W"
cpu() { # label command...
  local label=$1; shift
  python3 - "$label" "$@" <<'EOF'
import os, subprocess, sys, time
label, cmd = sys.argv[1], sys.argv[2:]
t0 = time.perf_counter()
p = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
_, st, ru = os.wait4(p.pid, 0)
print(f"{label}\tcpu {ru.ru_utime + ru.ru_stime:.2f}\twall {time.perf_counter() - t0:.2f}\texit {os.waitstatus_to_exitcode(st)}")
EOF
}
ls "$LL"/*.ll > "$W/all.txt"
n=$(wc -l < "$W/all.txt" | tr -d ' ')
bytes=$(cat $(cat "$W/all.txt") | wc -c | tr -d ' ')
echo "modules $n, IR bytes $bytes, jobs $JOBS"

# A. tiny modules (the smallest captured ones)
mkdir -p "$W/tiny"
for f in $(ls -S "$LL"/*.ll | tail -64); do cp "$f" "$W/tiny/"; done
echo "tiny: $(cat "$W"/tiny/*.ll | wc -c | tr -d ' ') bytes in 64 modules"
cpu "A1 64 tiny modules, 64 drivers (serial)" /bin/sh -c "cd $W/tiny && for f in *.ll; do /usr/bin/clang -O0 -ffunction-sections -c -x ir \$f --target=$TRIPLE; done"
cpu "A2 64 tiny modules, 1 driver" /bin/sh -c "cd $W/tiny && /usr/bin/clang -O0 -ffunction-sections -c -x ir *.ll --target=$TRIPLE"
cpu "A3 1 tiny module, 1 driver x64 (same file)" /bin/sh -c "cd $W/tiny && f=\$(ls *.ll | head -1); for i in \$(seq 64); do /usr/bin/clang -O0 -c -x ir \$f --target=$TRIPLE -o /dev/null; done"

# B. what Spacebound does
mkdir -p "$W/b"; for f in $(cat "$W/all.txt"); do ln -s "$f" "$W/b/"; done
cpu "B1 apple clang -O0, batches of 64, -P $JOBS" /bin/sh -c "cd $W/b && ls *.ll | xargs -P $JOBS -n 64 /usr/bin/clang -O0 -ffunction-sections -c -x ir --target=$TRIPLE"
cpu "B2 apple clang -O2, batches of 64, -P $JOBS" /bin/sh -c "cd $W/b && ls *.ll | xargs -P $JOBS -n 64 /usr/bin/clang -O2 -ffunction-sections -c -x ir --target=$TRIPLE"

# C. parse vs codegen (Homebrew LLVM)
mkdir -p "$W/c"
cpu "C1 llvm-as (parse+verify+write bitcode)" /bin/sh -c "cat $W/all.txt | xargs -P $JOBS -n 64 sh -c 'for f; do $L/llvm-as \"\$f\" -o $W/c/\$(basename \$f .ll).bc; done' _"
cpu "C2 llc -O0 from bitcode" /bin/sh -c "ls $W/c/*.bc | xargs -P $JOBS -n 64 sh -c 'for f; do $L/llc -O0 -filetype=obj -function-sections \"\$f\" -o \"\$f.o\"; done' _"
cpu "C3 llc -O0 from text" /bin/sh -c "cat $W/all.txt | xargs -P $JOBS -n 64 sh -c 'for f; do $L/llc -O0 -filetype=obj -function-sections \"\$f\" -o $W/c/\$(basename \$f .ll).t.o; done' _"
cpu "C4 opt mem2reg + llc -O0 (bitcode)" /bin/sh -c "ls $W/c/*.bc | xargs -P $JOBS -n 64 sh -c 'for f; do $L/opt -passes=mem2reg \"\$f\" -o \"\$f.m2r\" && $L/llc -O0 -filetype=obj -function-sections \"\$f.m2r\" -o \"\$f.m2r.o\"; done' _"
echo "C text sizes: llc-O0 $(size $W/c/*.bc.o | awk 'NR>1{t+=$1} END{print t}') m2r+llc-O0 $(size $W/c/*.m2r.o | awk 'NR>1{t+=$1} END{print t}')"

# D. merged modules
mkdir -p "$W/d"
split -l 64 "$W/all.txt" "$W/d/group-"
cpu "D1 llvm-link 64 modules per group" /bin/sh -c "ls $W/d/group-* | xargs -P $JOBS -n 1 sh -c '$L/llvm-link -o \"\$1.bc\" \$(cat \"\$1\")' _"
cpu "D2 apple clang -O0 per merged group" /bin/sh -c "ls $W/d/group-*.bc | xargs -P $JOBS -n 1 /usr/bin/clang -O0 -ffunction-sections -c -x ir --target=$TRIPLE"
echo "D text: $(size $W/d/*.o 2>/dev/null | awk 'NR>1{t+=$1} END{print t}')"

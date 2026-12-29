#!/bin/bash
# OpenJDK.swift discoverJavaHomeFromRuntime runs `java -XshowSettings:properties
# -version` and calls waitUntilExit() before reading the pipe. The JVM prints
# java.class.path, which comes from CLASSPATH. With a CLASSPATH longer than the
# pipe buffer the child blocks on write and the build waits forever.
# Benign: a long CLASSPATH of nonexistent directories, JAVA_HOME unset, a 60 s
# watchdog, and a control run with a short CLASSPATH.
source "$(dirname "$0")/env.sh"
set -u
LOG="$RAW/pipe-deadlock.log"; : > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }
long=$(python3 -c "print(':'.join('/nonexistent/dir%05d' for i in range(5000)))")
say "CLASSPATH length: ${#long} bytes; java on PATH: $(command -v java)"
try() { # try <label> <classpath>
  local label="$1" cp="$2" t0=$(date +%s)
  env -u JAVA_HOME CLASSPATH="$cp" "$SB" build --no-cache -j 4 "$W/in/hello.jar" -o "$W/out/pipe-$label" >"$W/out/pipe-$label.log" 2>&1 &
  local pid=$!
  for i in $(seq 1 60); do kill -0 $pid 2>/dev/null || break; sleep 1; done
  if kill -0 $pid 2>/dev/null; then
    say "$label: still running after 60 s; process tree:"
    ps -o pid,ppid,stat,etime,command -g $(ps -o pgid= -p $pid | tr -d ' ') 2>/dev/null | cut -c1-150 | tee -a "$LOG"
    pkill -P $pid; kill $pid; wait $pid 2>/dev/null
    say "$label: HUNG (killed by watchdog)"
  else
    wait $pid; say "$label: exit=$? after $(( $(date +%s) - t0 )) s"
  fi
}
try short "/nonexistent/one"
try long "$long"

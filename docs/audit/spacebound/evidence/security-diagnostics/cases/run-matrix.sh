#!/bin/bash
# Exit-code / diagnostic matrix. Every build uses --no-cache or a cache under
# /tmp, never the default cache. Results: raw/<case>.{status,stdout,stderr}.
source "$(dirname "$0")/env.sh"
set -u
cd "$W"
IN="$W/in"
O="$W/out"; rm -rf "$O"; mkdir -p "$O"
B=(build --no-cache -j 4)

# --- success ---------------------------------------------------------------
run m01-success-jar          "$SB" "${B[@]}" "$IN/hello.jar" -o "$O/hello"
run m01b-success-dir         "$SB" "${B[@]}" --main-class Hello "$IN/classes/hello" -o "$O/hello-dir"
run m01c-success-nodefault   "$SB" "${B[@]}" --no-default-jdk "$IN/hello.jar" -o "$O/hello-nd"

# --- inputs ----------------------------------------------------------------
run m02-missing-input        "$SB" "${B[@]}" "$IN/does-not-exist.jar" -o "$O/x"
run m02b-missing-input-dir   "$SB" "${B[@]}" "$IN/does-not-exist" -o "$O/x"
run m02c-wrong-extension     "$SB" "${B[@]}" "$CASES/env.sh" -o "$O/x"
run m03-text-named-jar       "$SB" "${B[@]}" "$IN/fake.jar" -o "$O/x"
run m03b-empty-jar           "$SB" "${B[@]}" "$IN/empty.jar" -o "$O/x"
run m03c-text-nested-jar     "$SB" "${B[@]}" "$IN/badnested.jar" -o "$O/x"
run m04-truncated-class-dir  "$SB" "${B[@]}" --main-class Hello "$IN/trunc-dir" -o "$O/x"
run m04b-truncated-class-jar "$SB" "${B[@]}" "$IN/trunc-helper.jar" -o "$O/x"
run m04c-truncated-class-jar-runtime "$SB" "${B[@]}" --missing-classes=runtime "$IN/trunc-helper.jar" -o "$O/trunc-rt"
run m04d-garbage-class-jar   "$SB" "${B[@]}" "$IN/garbage-helper.jar" -o "$O/x"
run m04e-garbage-class-jar-runtime "$SB" "${B[@]}" --missing-classes=runtime "$IN/garbage-helper.jar" -o "$O/garbage-rt"
run m04f-garbage-class-dir   "$SB" "${B[@]}" --main-class Main "$IN/garbage-helper" -o "$O/x"

# --- class-file version ------------------------------------------------------
run m05-v27-dir              "$SB" "${B[@]}" --main-class New "$IN/classes/v27" -o "$O/x"
run m05b-v27-jar             "$SB" "${B[@]}" "$IN/v27.jar" -o "$O/x"
run m05c-v27-helper-jar      "$SB" "${B[@]}" "$IN/v27-helper.jar" -o "$O/x"
run m05d-v27-helper-jar-runtime "$SB" "${B[@]}" --missing-classes=runtime "$IN/v27-helper.jar" -o "$O/v27-rt"
run m05e-v27-helper-dir      "$SB" "${B[@]}" --main-class Main "$IN/v27-helper" -o "$O/x"

# --- main class ----------------------------------------------------------------
run m06-main-not-found       "$SB" "${B[@]}" --main-class does.not.Exist "$IN/hello.jar" -o "$O/x"
run m06b-no-manifest         "$SB" "${B[@]}" "$IN/hello-nomanifest.jar" -o "$O/x"
run m06c-ambiguous-main      "$SB" "${B[@]}" "$IN/classes/twomain" -o "$O/x"
run m06d-no-main-method      "$SB" "${B[@]}" --main-class NoMain "$IN/classes/nomain" -o "$O/x"
run m06e-no-main-anywhere    "$SB" "${B[@]}" "$IN/classes/nomain" -o "$O/x"

# --- duplicates ----------------------------------------------------------------
run m07-dup-dirs             "$SB" "${B[@]}" --main-class Dup "$IN/classes/dup1" "$IN/classes/dup2" -o "$O/x"
run m07b-dup-jars            "$SB" "${B[@]}" --main-class Dup "$IN/dup1.jar" "$IN/dup2.jar" -o "$O/x"
run m07c-dup-jar-dir         "$SB" "${B[@]}" --main-class Dup "$IN/dup1.jar" "$IN/classes/dup2" -o "$O/x"
run m07d-same-input-twice    "$SB" "${B[@]}" "$IN/hello.jar" "$IN/hello.jar" -o "$O/x"

# --- unresolved classes ----------------------------------------------------------
run m08-unresolved-jar       "$SB" "${B[@]}" "$IN/unresolved-only.jar" -o "$O/x"
run m08b-unresolved-dir      "$SB" "${B[@]}" --main-class Main "$IN/unresolved-only" -o "$O/x"
run m08c-unresolved-runtime  "$SB" "${B[@]}" --missing-classes=runtime "$IN/unresolved-only.jar" -o "$O/unres-rt"
run m08d-unresolved-verbose  "$SB" "${B[@]}" -v "$IN/unresolved-only.jar" -o "$O/x"
run m08e-unresolved-why      "$SB" "${B[@]}" --why Helper --why Main.main "$IN/unresolved-only.jar" -o "$O/x"
if [ -x "$O/unres-rt" ]; then
  run m08f-unresolved-runtime-run0 "$O/unres-rt"
  run m08g-unresolved-runtime-run1 "$O/unres-rt" go
fi

# --- nesting ---------------------------------------------------------------------
for d in 1 7 8 9 10; do
  run m09-nest$d             "$SB" "${B[@]}" --main-class Hello "$IN/nest$d.jar" -o "$O/nest$d"
done

# --- toolchain / link ----------------------------------------------------------
run m10-clang-missing        "$SB" "${B[@]}" --clang /nonexistent/clang "$IN/hello.jar" -o "$O/x"
run m10b-clang-not-clang     "$SB" "${B[@]}" --clang /usr/bin/false "$IN/hello.jar" -o "$O/x"
run m10c-clang-linkfail      "$SB" "${B[@]}" --clang "$CASES/fake-clang-linkfail.sh" "$IN/hello.jar" -o "$O/x"
run m10d-jdk25-default       "$SB" "${B[@]}" --jdk "$JDK25" "$IN/hello.jar" -o "$O/x"
run m10e-jdk-nonexistent     "$SB" "${B[@]}" --jdk /nonexistent/jdk "$IN/hello.jar" -o "$O/x"
run m10f-output-dir-missing  "$SB" "${B[@]}" "$IN/hello.jar" -o /nonexistent-dir/app
mkdir -p "$O/isadir"
run m10g-output-is-dir       "$SB" "${B[@]}" "$IN/hello.jar" -o "$O/isadir"
run m10h-stats-unwritable    "$SB" "${B[@]}" "$IN/hello.jar" -o "$O/hello-stats" --stats-json /nonexistent-dir/s.json

# --- usage errors ----------------------------------------------------------------
run u01-bare                 "$SB"
run u02-unknown-flag         "$SB" build --no-such-flag "$IN/hello.jar"
run u03-dev-release          "$SB" build --dev --release "$IN/hello.jar" -o "$O/x"
run u04-no-inputs            "$SB" build -o "$O/x"
run u05-nocache-cachedir     "$SB" build --no-cache --cache-dir /tmp/x "$IN/hello.jar"
run u06-bad-opt-level        "$SB" build -O3 "$IN/hello.jar"
run u07-bad-enum             "$SB" build --missing-classes=maybe "$IN/hello.jar"
run u08-unknown-subcommand   "$SB" frobnicate
run u09-jobs-zero            "$SB" build --no-cache -j 0 "$IN/hello.jar" -o "$O/hello-j0"
run u10-jobs-negative        "$SB" build --no-cache -j -3 "$IN/hello.jar" -o "$O/hello-jneg"
run u11-empty-cache-dir      "$SB" build --cache-dir "" "$IN/hello.jar" -o "$O/x"
run u12-help                 "$SB" build --help
echo matrix done

#!/usr/bin/env bash
# Development profile gate (macOS/Linux with a JDK 21 that has jmods).
# 1. A fixture with frame-allocatable objects behaves like the JVM with --dev
#    and --dev -O2, while standard -O0 places objects on the stack and --dev
#    places none.
# 2. An edit/rebuild loop regenerates one module for a body edit, updates the
#    native result, and reuses the cached object when the edit is reverted.
# 3. Optional suites run with --dev: scripts/check-dev-profile.sh core classes ...
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

if [ "$#" -gt 0 ]; then
  SUITES=("$@")
else
  SUITES=(core classes phase8)
fi

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }
[ -f "$JAVA_HOME/jmods/java.base.jmod" ] || { echo "JDK has no jmods/java.base.jmod ($JAVA_HOME)"; exit 2; }

# A caller that named a compiler built it already.
if [ -z "$SB_GIVEN_COMPILER" ]; then
  swift build -c release --build-system native 2>&1 | grep -E "error:" && exit 1 || true
  SPACEBOUND=.build/release/spacebound
fi
case $SPACEBOUND in /*) ;; *) SPACEBOUND=$PWD/$SPACEBOUND ;; esac
"$SPACEBOUND" version

OUT=$SB_CHECK_TMP/spacebound-dev-profile
rm -rf "$OUT"
mkdir -p "$OUT/stack/classes"
fail=0

# 1. StackObjects fixture: parity and profile stats.
javac --release 21 -d "$OUT/stack/classes" fixtures/gc/src/StackObjects.java
java -cp "$OUT/stack/classes" StackObjects >"$OUT/stack/jvm.out" 2>"$OUT/stack/jvm.err"
for entry in "dev:--dev" "dev2:--dev -O2" "rel:--release" "std:-O0"; do
  label=${entry%%:*}
  flags=${entry#*:}
  set +e
  "$SPACEBOUND" build $flags --jdk "$JAVA_HOME" --main-class StackObjects \
    --cache-dir "$OUT/stack/cache" --stats-json "$OUT/stack/$label.json" \
    -o "$OUT/stack/app-$label" "$OUT/stack/classes" >"$OUT/stack/$label.build.log" 2>&1
  code=$?
  "$OUT/stack/app-$label" >"$OUT/stack/$label.out" 2>"$OUT/stack/$label.err"
  run=$?
  set -e
  if [ "$code" != 0 ] || [ "$run" != 0 ] || ! cmp -s "$OUT/stack/jvm.out" "$OUT/stack/$label.out"; then
    echo "FAIL stack $flags: build=$code run=$run"; tail -10 "$OUT/stack/$label.build.log"; fail=1
  else
    echo "ok stack $flags"
  fi
done
python3 - "$OUT/stack" <<'EOF' || fail=1
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
dev = json.loads((root / "dev.json").read_text())
dev2 = json.loads((root / "dev2.json").read_text())
rel = json.loads((root / "rel.json").read_text())
std = json.loads((root / "std.json").read_text())
assert dev["profile"] == "dev" and dev["opt_level"] == "0", dev.get("profile")
assert dev2["profile"] == "dev" and dev2["opt_level"] == "2", dev2.get("profile")
assert rel["profile"] == "release" and rel["opt_level"] == "2", rel.get("profile")
assert rel["stack_objects_placed"] > 0, rel["stack_objects_placed"]
assert std["profile"] == "default" and std["opt_level"] == "0"
assert dev["stack_objects_placed"] == 0 and dev2["stack_objects_placed"] == 0
assert std["stack_objects_placed"] > 0, std["stack_objects_placed"]
assert dev["seconds"]["stack_objects"] == 0
print("ok stack_objects: standard placed %d in %d methods, dev placed 0" %
      (std["stack_objects_placed"], std["stack_objects_methods"]))
EOF

# 2. Edit/rebuild/run with a body edit and a reverted edit.
mkdir -p "$OUT/edit/src" "$OUT/edit/classes"
cat >"$OUT/edit/src/Edit.java" <<'JAVA'
public class Edit {
    static int value() { return 41; }
    public static void main(String[] args) { System.out.println("value=" + value()); }
}
JAVA
build_edit() { # label
  "$SPACEBOUND" build --dev --no-default-jdk --main-class Edit --cache-dir "$OUT/edit/cache" \
    --stats-json "$OUT/edit/$1.json" -o "$OUT/edit/app" "$OUT/edit/classes" >"$OUT/edit/$1.log" 2>&1 || {
    echo "FAIL edit build $1"; tail -10 "$OUT/edit/$1.log"; return 1; }
  "$OUT/edit/app"
}
check_value() { # label expected
  build_edit "$1" >/dev/null || return 1
  local got
  got=$("$OUT/edit/app")
  if [ "$got" != "$2" ]; then
    echo "FAIL edit $1: got '$got', want '$2'"; tail -5 "$OUT/edit/$1.log"; return 1
  fi
  echo "ok edit $1: $got"
}
javac --release 21 -d "$OUT/edit/classes" "$OUT/edit/src/Edit.java"
check_value first "value=41" || fail=1
check_value unchanged "value=41" || fail=1
python3 - "$OUT/edit/src/Edit.java" <<'REPLACE' || fail=1
import sys
from pathlib import Path
p = Path(sys.argv[1])
text = p.read_text()
assert "return 41;" in text
# A string concatenation adds a BootstrapMethods entry as well as changing the body.
p.write_text(text.replace("return 41;", 'return ("changed" + (41 + 58)).length();'))
REPLACE
javac --release 21 -d "$OUT/edit/classes" "$OUT/edit/src/Edit.java"
check_value edited "value=9" || fail=1
python3 - "$OUT/edit/src/Edit.java" <<'REPLACE' || fail=1
import sys
from pathlib import Path
p = Path(sys.argv[1])
text = p.read_text()
assert '("changed" + (41 + 58)).length()' in text
p.write_text(text.replace('return ("changed" + (41 + 58)).length();', "return 41;"))
REPLACE
javac --release 21 -d "$OUT/edit/classes" "$OUT/edit/src/Edit.java"
check_value reverted "value=41" || fail=1
python3 - "$OUT/edit" <<'EOF' || fail=1
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
first = json.loads((root / "first.json").read_text())
edited = json.loads((root / "edited.json").read_text())
reverted = json.loads((root / "reverted.json").read_text())
unchanged = json.loads((root / "unchanged.json").read_text())
assert edited["modules_regenerated"] == 1, edited["modules_regenerated"]
assert edited["changed_modules"] == ["Edit"], edited["changed_modules"]
assert edited["module_miss_reasons"].get("method body changed") == 1, edited["module_miss_reasons"]
assert reverted["modules_regenerated"] == 0, reverted["modules_regenerated"]
assert reverted["modules_reused"] == 1, reverted["modules_reused"]
assert unchanged["up_to_date"] is True
print("ok incremental edits: body edit rebuilt 1 module, revert reused cached object")
EOF

# 2b. A body edit reuses callers; a structural edit invalidates dependents.
mkdir -p "$OUT/struct/src" "$OUT/struct/classes"
cat >"$OUT/struct/src/Helper.java" <<'JAVA'
public class Helper {
    static int value() { return 7; }
}
JAVA
cat >"$OUT/struct/src/Main.java" <<'JAVA'
public class Main {
    public static void main(String[] args) { System.out.println("v=" + Helper.value()); }
}
JAVA
build_struct() { # label
  javac --release 21 -d "$OUT/struct/classes" "$OUT/struct/src"/*.java
  "$SPACEBOUND" build --dev --no-default-jdk --main-class Main --cache-dir "$OUT/struct/cache" \
    --stats-json "$OUT/struct/$1.json" -o "$OUT/struct/app" "$OUT/struct/classes" >"$OUT/struct/$1.log" 2>&1 || {
    echo "FAIL struct build $1"; tail -10 "$OUT/struct/$1.log"; return 1; }
  "$OUT/struct/app"
}
build_struct first >/dev/null || fail=1
python3 - "$OUT/struct/src/Helper.java" <<'REPLACE' || fail=1
import sys
from pathlib import Path
p = Path(sys.argv[1])
text = p.read_text()
assert "return 7;" in text
p.write_text(text.replace("return 7;", 'return "body".length() + 7;'))
REPLACE
got=$(build_struct body) || fail=1
if [ "$got" = "v=11" ]; then echo "ok struct body edit: v=11"; else echo "FAIL struct body edit: $got"; fail=1; fi
python3 - "$OUT/struct/src/Helper.java" <<'REPLACE' || fail=1
import sys
from pathlib import Path
p = Path(sys.argv[1])
text = p.read_text()
needle = 'static int value() { return "body".length() + 7; }'
assert needle in text
p.write_text(text.replace(needle, needle + "\n    static int added() { return 0; }"))
REPLACE
got=$(build_struct structure) || fail=1
if [ "$got" = "v=11" ]; then echo "ok struct structural edit: v=11"; else echo "FAIL struct structural edit: $got"; fail=1; fi
python3 - "$OUT/struct" <<'EOF' || fail=1
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
body = json.loads((root / "body.json").read_text())
structure = json.loads((root / "structure.json").read_text())
assert body["modules_regenerated"] == 1, body["modules_regenerated"]
assert body["changed_modules"] == ["Helper"], body["changed_modules"]
assert body["module_miss_reasons"].get("method body changed") == 1, body["module_miss_reasons"]
regenerated = set(structure["changed_modules"])
assert regenerated == {"Main", "Helper"}, regenerated
reasons = structure["module_miss_reasons"]
assert reasons.get("class structure/metadata changed") == 1, reasons
assert reasons.get("dependency changed") == 1, reasons
print("ok structural invalidation: callers of Helper regenerated with it")
EOF

# 3. Existing parity suites with --dev injected into every build.
wrapper="$PWD/.build/spacebound-dev"
cat >"$wrapper" <<WRAPPER
#!/usr/bin/env bash
real="$SPACEBOUND"
case "\${1:-}" in
  build) shift; exec "\$real" build --dev "\$@" ;;
  *) exec "\$real" "\$@" ;;
esac
WRAPPER
chmod +x "$wrapper"
for suite in "${SUITES[@]}"; do
  echo "==> dev $suite"
  if SPACEBOUND="$wrapper" "scripts/check-$suite.sh" >"$OUT/suite-$suite.log" 2>&1; then
    echo "ok suite $suite ($(grep -c '^ok' "$OUT/suite-$suite.log" || true) checks)"
  else
    echo "FAIL suite $suite"; tail -20 "$OUT/suite-$suite.log"; fail=1
  fi
done

if [ "$fail" = 0 ]; then echo "DEV PROFILE PASSED"; else echo "DEV PROFILE FAILED"; exit 1; fi

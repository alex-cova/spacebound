#!/usr/bin/env bash
# PetClinic Kotlin gate: check out spring-petclinic-kotlin at a pinned commit,
# build its Boot jar, build it with Spacebound, then run the same HTTP checks on both.
# With JDK 21, --missing-classes=runtime and --reflection=app the jar compiles and
# links with 0 diagnostics, starts, and serves the home and owner search pages,
# vets views, owner search/details/forms and validation, pet/visit forms,
# /oups, and the actuator root and health endpoints like the JVM.
# The project asks for a JDK 17 toolchain (jvmToolchain(17)); on a host with
# only newer JDKs, Gradle fails before building unless a JDK 17 is supplied
# (for example JAVA_HOME pointing at Temurin 17 for the ./gradlew step).
# SPACEBOUND_JDK_HOME selects the JDK 21 with jmods used for --jdk; otherwise
# java on PATH decides it.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
REPO=https://github.com/spring-petclinic/spring-petclinic-kotlin
PETCLINIC_COMMIT=${PETCLINIC_COMMIT:-a2a84574c73051783dbe6ef8dc02490a47ebc0c0}
CLONE_DIR=${PETCLINIC_DIR:-$SB_CHECK_TMP/spring-petclinic-kotlin}
NATIVE_OUT=${NATIVE_OUT:-$SB_CHECK_TMP/spacebound-petclinic}

command -v git >/dev/null || { echo "need git on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
command -v python3 >/dev/null || { echo "need python3 on PATH"; exit 2; }
SPACEBOUND_JDK=${SPACEBOUND_JDK_HOME:-$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')}
[ -f "$SPACEBOUND_JDK/jmods/java.base.jmod" ] || {
  echo "need a JDK 21 with jmods (set SPACEBOUND_JDK_HOME)"; exit 2; }

if [ "${SPACEBOUND_BUILD:-1}" = 1 ]; then
  swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
fi
mkdir -p "$NATIVE_OUT"

if [ -n "${PETCLINIC_JAR:-}" ]; then
  JAR=$PETCLINIC_JAR
  [ -f "$JAR" ] || { echo "PETCLINIC_JAR not found: $JAR"; exit 2; }
else
  if [ "$(git -C "$CLONE_DIR" rev-parse HEAD 2>/dev/null || true)" != "$PETCLINIC_COMMIT" ]; then
    if [ -d "$CLONE_DIR/.git" ]; then
      echo "checking out $PETCLINIC_COMMIT in $CLONE_DIR"
      git -C "$CLONE_DIR" fetch origin "$PETCLINIC_COMMIT" 2>&1 | tail -n 3 || true
      git -C "$CLONE_DIR" checkout --detach "$PETCLINIC_COMMIT" 2>&1 | tail -n 3
    else
      echo "cloning $REPO at $PETCLINIC_COMMIT -> $CLONE_DIR"
      mkdir -p "$CLONE_DIR"
      git -C "$CLONE_DIR" init -q
      git -C "$CLONE_DIR" remote add origin "$REPO" 2>/dev/null || true
      git -C "$CLONE_DIR" fetch --depth 1 origin "$PETCLINIC_COMMIT" 2>&1 | tail -n 3
      git -C "$CLONE_DIR" checkout --detach FETCH_HEAD 2>&1 | tail -n 3
    fi
  fi

  echo "building Boot jar (tests skipped)"
  (cd "$CLONE_DIR" && ./gradlew bootJar -x test --console=plain 2>&1 | tail -n 5)

  JAR=$(ls "$CLONE_DIR"/build/libs/spring-petclinic-kotlin-*.jar 2>/dev/null | head -n 1)
fi
[ -n "${JAR:-}" ] || { echo "FAIL petclinic: no Boot jar in $CLONE_DIR/build/libs"; exit 1; }
echo "jar: $JAR ($(du -h "$JAR" | cut -f1))"

BUILD_LOG="$NATIVE_OUT/petclinic.build.log"
STATS_JSON="$NATIVE_OUT/petclinic-stats.json"
BIN="$NATIVE_OUT/petclinic"

set +e
"$SPACEBOUND" build "$JAR" -o "$BIN" --jdk "$SPACEBOUND_JDK" \
  --missing-classes=runtime --reflection=app "$@" --stats-json "$STATS_JSON" >"$BUILD_LOG" 2>&1
code=$?
set -e
echo "spacebound build exit: $code"

if [ "$code" -ne 0 ] || [ ! -f "$STATS_JSON" ]; then
  tail -n 10 "$BUILD_LOG"
  exit 1
fi
python3 - "$STATS_JSON" <<'EOF'
import json, sys
s = json.load(open(sys.argv[1]))
print("main_class=%s classes_loaded=%d methods_reachable=%d diagnostics=%d linked=%s" % (
    s.get("main_class"), s.get("classes_loaded", 0),
    s.get("methods_reachable", 0), s.get("diagnostics", 0), s.get("linked")))
EOF

[ -x "$BIN" ] || { echo "FAIL petclinic: build exited 0 but $BIN is missing"; exit 1; }
NATIVE_PORT=${NATIVE_PORT:-18083}
run_checks() {
local server=$1 NATIVE_OUT=$2
shift 2
mkdir -p "$NATIVE_OUT"
echo "trying $server on port $NATIVE_PORT"
SERVER_PORT=$NATIVE_PORT SERVER_ADDRESS=127.0.0.1 "$@" >"$NATIVE_OUT/petclinic.run.out" 2>"$NATIVE_OUT/petclinic.run.err" &
pid=$!
cleanup() {
  if [ -n "${pid:-}" ]; then
    kill -TERM "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
}
trap cleanup EXIT
served=0
for _ in $(seq 120); do
  if curl -fsS -m 1 "http://127.0.0.1:$NATIVE_PORT/" -o "$NATIVE_OUT/petclinic.root.html" 2>/dev/null; then
    served=1
    break
  fi
  kill -0 "$pid" 2>/dev/null || break
  sleep 0.5
done
if [ "$served" -ne 1 ]; then
  status=0
  kill -0 "$pid" 2>/dev/null || wait "$pid" || status=$?
  kill -TERM "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  echo "FAIL petclinic: $server did not serve / on port $NATIVE_PORT (status $status)"
  tail -n 30 "$NATIVE_OUT/petclinic.run.out" "$NATIVE_OUT/petclinic.run.err"
  exit 1
fi
fail=0
fetch() { # name path [curl options...]
  local name=$1 path=$2
  shift 2
  curl -sS -m 20 -o "$NATIVE_OUT/petclinic.$name.body" \
    -D "$NATIVE_OUT/petclinic.$name.headers" -w '%{http_code}' \
    "$@" "http://127.0.0.1:$NATIVE_PORT$path" | tee "$NATIVE_OUT/petclinic.$name.status"
}
check_status() { # name want got
  if [ "$3" = "$2" ]; then
    echo "ok $1-status($3)"
  else
    echo "FAIL $1: status $3, want $2"
    fail=1
  fi
}
check_contains() { # name text
  if grep -qF -- "$2" "$NATIVE_OUT/petclinic.$1.body"; then
    echo "ok $1-body"
  else
    echo "FAIL $1: missing '$2'"
    fail=1
  fi
}
check_location() { # name want
  local location
  location=$(sed -n 's/^[Ll]ocation: *//p' "$NATIVE_OUT/petclinic.$1.headers" | tr -d '\r')
  if [ "$location" = "$2" ]; then
    echo "ok $1-location"
  else
    echo "FAIL $1: location '$location', want '$2'"
    fail=1
  fi
}

root_code=$(fetch root "/")
owners_code=$(fetch owners "/owners/find")
check_status root 200 "$root_code"
check_status owners 200 "$owners_code"
check_contains root '<title>PetClinic :: a Spring Framework demonstration'
check_contains owners '<title>PetClinic :: a Spring Framework demonstration'

# Vets and JSON/XML views through repositories, Hibernate and Jackson.
vets_code=$(fetch vets "/vets.html")
check_status vets 200 "$vets_code"
check_contains vets 'Veterinarians'
check_contains vets 'James'
check_contains vets 'radiology'
vets_json_code=$(fetch vets-json "/vets.json")
check_status vets-json 200 "$vets_json_code"
check_contains vets-json '"vetList"'
check_contains vets-json '"Carter"'
vets_xml_code=$(fetch vets-xml "/vets.xml")
check_status vets-xml 200 "$vets_xml_code"
check_contains vets-xml '"vetList"'

# Owner search submit (the Kotlin 4.2.0 form is GET /owners), details and forms.
search_one=$(fetch search-one "/owners?lastName=Franklin")
check_status search-one 302 "$search_one"
check_location search-one "/owners/1"
search_many=$(fetch search-many "/owners?lastName=Davis")
check_status search-many 200 "$search_many"
check_contains search-many 'Betty Davis'
search_none=$(fetch search-none "/owners?lastName=Zzzzz")
check_status search-none 200 "$search_none"
check_contains search-none 'has not been found'
owner_code=$(fetch owner "/owners/6")
check_status owner 200 "$owner_code"
check_contains owner 'Jean Coleman'
check_contains owner 'Samantha'
check_contains owner 'rabies shot'
owner_new_code=$(fetch owner-new "/owners/new")
check_status owner-new 200 "$owner_new_code"
check_contains owner-new 'Add Owner'
owner_edit_code=$(fetch owner-edit "/owners/1/edit")
check_status owner-edit 200 "$owner_edit_code"
check_contains owner-edit 'Update Owner'
check_contains owner-edit 'George'
invalid_code=$(fetch owner-invalid "/owners/new" -X POST \
  -d 'firstName=&lastName=&address=&city=&telephone=')
check_status owner-invalid 200 "$invalid_code"
check_contains owner-invalid 'must not be empty'
edit_invalid_code=$(fetch owner-edit-invalid "/owners/1/edit" -X POST \
  -d 'firstName=&lastName=&address=&city=&telephone=')
check_status owner-edit-invalid 200 "$edit_invalid_code"
check_contains owner-edit-invalid 'must not be empty'
create_code=$(fetch owner-create "/owners/new" -X POST \
  -d 'firstName=Test&lastName=Owner&address=1+Main+St&city=Springfield&telephone=6085550000')
check_status owner-create 302 "$create_code"
edit_code=$(fetch owner-save "/owners/1/edit" -X POST \
  -d 'firstName=George&lastName=Franklin&address=110+W.+Liberty+St.&city=Madison&telephone=6085551023')
check_status owner-save 302 "$edit_code"
check_location owner-save "/owners/1"

# Pet and visit pages exercise the other lazy associations and form binders.
pet_new_code=$(fetch pet-new "/owners/1/pets/new")
check_status pet-new 200 "$pet_new_code"
pet_edit_code=$(fetch pet-edit "/owners/1/pets/1/edit")
check_status pet-edit 200 "$pet_edit_code"
check_contains pet-edit 'Leo'
visit_code=$(fetch visit-new "/owners/1/pets/1/visits/new")
check_status visit-new 200 "$visit_code"
check_contains visit-new 'Leo'
pet_save_code=$(fetch pet-save "/owners/1/pets/new" -X POST \
  -d 'name=Buddy&birthDate=2020-01-02&type=dog')
check_status pet-save 302 "$pet_save_code"
visit_save_code=$(fetch visit-save "/owners/1/pets/1/visits/new" -X POST \
  -d 'date=2025-01-02&description=checkup')
check_status visit-save 302 "$visit_save_code"

# Read the persisted rows back from this process's fresh H2 database.
check_status owner-created 200 "$(fetch owner-created /owners/11)"
check_contains owner-created 'Test Owner'
check_contains owner-created 'Springfield'
check_status owner-updated 200 "$(fetch owner-updated /owners/1)"
check_contains owner-updated 'Buddy'
check_contains owner-updated 'checkup'
check_contains owner-updated '6085551023'

# The error route keeps its 500 JSON shape; actuator endpoints keep DTO getters.
oups_code=$(fetch oups "/oups")
check_status oups 500 "$oups_code"
check_contains oups '"status":500'
actuator_code=$(fetch actuator "/actuator")
check_status actuator 200 "$actuator_code"
check_contains actuator '"_links"'
check_contains actuator '"health"'
health_code=$(fetch health "/actuator/health")
check_status health 200 "$health_code"
check_contains health '"status":"UP"'

cleanup
pid=
trap - EXIT
if [ "$fail" = 0 ]; then
  echo "ok PetClinic on $server"
else
  echo "FAIL petclinic: unexpected $server response"
  tail -n 30 "$NATIVE_OUT/petclinic.run.out" "$NATIVE_OUT/petclinic.run.err"
  return 1
fi
}

run_checks JVM "$NATIVE_OUT/jvm" java -jar "$JAR"
run_checks native "$NATIVE_OUT" "$BIN"
python3 - "$NATIVE_OUT" <<'EOF'
import json
import pathlib
import re
import sys

native = pathlib.Path(sys.argv[1])
jvm = native / "jvm"

def response(directory, name):
    status = (directory / (name + ".status")).read_text()
    headers = (directory / (name + ".headers")).read_text().splitlines()
    locations = [line.split(":", 1)[1].strip() for line in headers if line.lower().startswith("location:")]
    body = (directory / (name + ".body")).read_text()
    if name in ("petclinic.actuator", "petclinic.oups", "petclinic.health", "petclinic.vets-json"):
        body = json.loads(body)
        if name == "petclinic.oups":
            del body["timestamp"]
    elif name in ("petclinic.owner-invalid", "petclinic.owner-edit-invalid"):
        # Bean Validation returns an unordered set of violations.
        body = re.sub(r'(<span class="help-inline">)(.*?)(</span>)',
                      lambda match: match[1] + "<br />".join(sorted(match[2].split("<br />"))) + match[3], body)
    return status, locations, body

failures = []
for path in sorted(jvm.glob("petclinic.*.status")):
    name = path.stem
    for key, expected, actual in zip(("status", "redirect", "body"), response(jvm, name), response(native, name)):
        if expected != actual:
            failures.append(f"{name} {key} differs")
if failures:
    sys.exit("\n".join(failures))
print("ok PetClinic JVM parity")
EOF

#!/bin/bash
# SEC-009, SEC-022: what a signalled or failed build leaves, and how soon it
# stops. The wrappers record their arguments, which name the build's temporary
# directory (Foundation ignores TMPDIR, and other builds share the real one).
NAME=sec009-022; . "$(dirname "$0")/env.sh"
mkdir -p cls out
cat > Main.java <<'J'
import java.net.http.HttpClient;

public class Main {
    public static void main(String[] args) {
        System.out.println(HttpClient.newHttpClient().version());
    }
}
J
javac --release 21 -d cls Main.java || exit 1
# A compiler that records its arguments and then waits, and one whose link
# fails.
cat > slow <<SH
#!/bin/sh
case "\$*" in *--version*|*-dumpmachine*) exec /usr/bin/clang "\$@";; esac
echo "\$PWD \$*" > "$W/args.\$\$"; touch "$W/compiling"; exec sleep 60
SH
cat > nolink <<SH
#!/bin/sh
case " \$* " in *" -c "*|*--version*|*-dumpmachine*) echo "\$PWD \$*" > "$W/args.\$\$"; exec /usr/bin/clang "\$@";; esac
echo "ld: simulated link failure" >&2; exit 1
SH
chmod +x slow nolink
left() {
  for dir in $(cat args.* | grep -oE '[^ @]*/spacebound-(build|link)-[0-9A-F-]{36}' | sort -u); do
    if [ -e "$dir" ]; then echo "  still there: $dir"; else echo "  removed: ${dir##*/}" | sed -E 's/-[0-9A-F-]{36}$/-<uuid>/'; fi
  done | sort | uniq -c
  echo "  next to -o: $(ls -A out | wc -l | tr -d ' ') entries (counts of temporary directories above)"
  rm -f args.*
}

echo "## SEC-009: signal while Clang runs"
for sig in SIGINT SIGTERM; do
  rm -f compiling
  python3 "$HERE/signals.py" --wait-for compiling --at 1:$sig -- "$SB" build --no-cache --clang "$W/slow" --main-class Main cls -o out/app
  left
done
echo "## SEC-009: link failure"
limit 600 "$SB" build --no-cache --clang "$W/nolink" --main-class Main cls -o out/app 2>&1 | head -3 | cut -c1-200
echo "[exit ${PIPESTATUS[0]}]"; left

echo "## SEC-022: signals during analysis"
limit 600 "$SB" build --no-cache --reflection=full --main-class Main cls -o out/app --stats-json s.json >/dev/null 2>&1
python3 -c 'import json;s=json.load(open("s.json"))["seconds"];print("undisturbed: total %.1f s; module generation starts after about %.1f s" % (s["total"], s["toolchain"]+s["load"]+s["reachability"]+s["analyze"]+s["layout"]+s["stack_objects"]))'
rm -f out/app
python3 "$HERE/signals.py" --at 0.3:SIGINT -- "$SB" build --no-cache --reflection=full --main-class Main cls -o out/app
python3 "$HERE/signals.py" --at 0.3:SIGINT --at 0.6:SIGINT --at 0.9:SIGINT -- "$SB" build --no-cache --reflection=full --main-class Main cls -o out/app
echo "  next to -o: $(ls -A out | wc -l | tr -d ' ') entries"

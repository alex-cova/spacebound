#!/bin/bash
# SEC-017: what a failed `lib` leaves of the previous library. A fake `ar`
# first on PATH fails, as a full disk would, with and without a partial file.
NAME=sec017; . "$(dirname "$0")/env.sh"
mkdir -p src util app none partial
echo 'public class Util { public static int one() { return 1; } }' > src/Util.java
echo 'public class Main { public static void main(String[] a) { System.out.println(Util.one()); } }' > src/Main.java
javac --release 21 -d util src/Util.java && javac --release 21 -d app -cp util src/Main.java || exit 1
printf '#!/bin/sh\necho "ar: no space left on device" >&2\nexit 1\n' > none/ar
printf '#!/bin/sh\nprintf "!<arch>\\n" > "$2"\necho "ar: no space left on device" >&2\nexit 1\n' > partial/ar
chmod +x none/ar partial/ar
state() { for f in l.a l.sbmeta; do if [ -e $f ]; then echo "  $f $(shasum -a 256 $f | cut -c1-12) $(stat -f %z $f) bytes"; else echo "  $f is missing"; fi; done; }
use() { rm -f main; run 600 "$SB" build --cache-dir cache --lib l.sbmeta --main-class Main app -o main; [ -x main ] && run 10 ./main; }

run 600 "$SB" lib --cache-dir cache --name l util; state; use
for fake in none partial; do
  echo; echo "## lib again, ar fails ($fake)"
  run 600 "$SB" lib --cache-dir cache --name l util >/dev/null
  PATH="$W/$fake:$PATH" run 600 "$SB" lib --cache-dir cache --name l util
  state; use
done

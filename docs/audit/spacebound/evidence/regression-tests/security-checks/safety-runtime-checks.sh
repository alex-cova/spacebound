#!/bin/bash
# Runtime checks of a generated program, compared with the JVM. SEC-024: values
# of SPACEBOUND_MAX_HEAP that the runtime cannot parse.
NAME=safety; . "$(dirname "$0")/env.sh"
mkdir src cls
cat > src/Main.java <<'J'
import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.nio.ByteBuffer;

public class Main {
    interface Check { Object run() throws Throwable; }
    static void check(String name, Check c) {
        try {
            System.out.println(name + ": " + c.run());
        } catch (Throwable t) {
            System.out.println(name + ": " + t.getClass().getName());
        }
    }
    static int depth(int n) { return depth(n + 1) + 1; }
    public static void main(String[] args) {
        int[] four = new int[4];
        int[] none = null;
        Object text = "x";
        Object[] strings = new String[1];
        check("index 4 of 4", () -> four[4 + args.length]);
        check("index -1", () -> four[-1 - args.length]);
        check("store past the end", () -> four[Integer.MAX_VALUE - args.length] = 1);
        check("null array", () -> none[0]);
        check("bad cast", () -> ((Integer) text).intValue());
        check("array store", () -> strings[0] = Integer.valueOf(1));
        check("negative size", () -> new int[-1 - args.length].length);
        check("too large", () -> new long[Integer.MAX_VALUE - args.length].length);
        check("divide by zero", () -> 1 / args.length);
        check("charAt", () -> "ab".charAt(2 + args.length));
        check("substring", () -> "ab".substring(3 + args.length));
        check("arraycopy bounds", () -> { System.arraycopy(four, 2, new int[4], 0, 3); return "copied"; });
        check("arraycopy type", () -> { System.arraycopy(four, 0, new long[4], 0, 1); return "copied"; });
        check("builder charAt", () -> new StringBuilder("ab").charAt(-1));
        check("buffer get", () -> ByteBuffer.allocate(4).getInt(1));
        check("direct buffer get", () -> ByteBuffer.allocateDirect(4).getInt(1));
        check("direct buffer put", () -> ByteBuffer.allocateDirect(4).put(4, (byte) 1));
        check("var handle", () -> {
            VarHandle ints = MethodHandles.arrayElementVarHandle(int[].class);
            return (int) ints.get(four, 4);
        });
        check("monitor not owned", () -> { text.notify(); return "notified"; });
        check("deep recursion", () -> depth(0));
        System.out.println("done");
    }
}
J
javac --release 21 -d cls src/Main.java || exit 1
limit 120 java -Xss1m -cp cls Main > jvm.txt 2>&1; echo "JVM exit $?"
for o in 0 2; do
  run 900 "$SB" build --cache-dir cache -O$o --main-class Main cls -o app$o
  limit 120 ./app$o > native$o.txt 2>&1; echo "native -O$o exit $?"
  if diff jvm.txt native$o.txt > diff$o.txt; then echo "-O$o output is identical to the JVM's"
  else echo "-O$o differs from the JVM:"; cat diff$o.txt | cut -c1-200; fi
done
echo "## with a heap limit (the JVM has one by default; a native program has none)"
for value in 1g 1GB 1GiB 1,g abc; do
  printf 'SPACEBOUND_MAX_HEAP=%-5s ' "$value"
  SPACEBOUND_MAX_HEAP=$value limit 120 ./app0 2>&1 | grep -E '^too large'
done
echo "JVM with the same kind of value: $(limit 60 java -Xmx1GiB -version 2>&1 | head -1)"
echo "JVM output:"; sed 's/^/  /' jvm.txt

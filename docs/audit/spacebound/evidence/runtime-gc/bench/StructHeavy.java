import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;

// What young collections cost when the program keeps many runtime structs
// (reflection objects, compiled patterns), which Spacebound rescans at every
// young collection, and interns strings and throws exceptions as it runs.
// Usage: StructHeavy <structs> <garbage>
// Keeps <structs> Method/Field objects and Patterns, then allocates <garbage>
// short-lived 24-byte objects; every 4096th iteration interns a new string and
// throws and catches an exception with a message.
public class StructHeavy {
    static final class Value {
        long a;
        Object b;
        Value(long a, Object b) { this.a = a; this.b = b; }
    }

    public int alpha, beta, gamma, delta;
    public void one() {}
    public void two() {}
    public void three() {}

    public static void main(String[] args) throws Exception {
        int structs = args.length > 0 ? Integer.parseInt(args[0]) : 100_000;
        long garbage = args.length > 1 ? Long.parseLong(args[1]) : 100_000_000L;
        long t0 = System.nanoTime();
        List<Object> kept = new ArrayList<>();
        while (kept.size() < structs) {
            for (Method m : StructHeavy.class.getDeclaredMethods()) kept.add(m);
            for (Field f : StructHeavy.class.getDeclaredFields()) kept.add(f);
            kept.add(Pattern.compile("a" + (kept.size() % 1000) + "b*"));
        }
        long t1 = System.nanoTime();
        Object[] ring = new Object[1024];
        List<String> names = new ArrayList<>();
        long sum = 0;
        for (long i = 0; i < garbage; i++) {
            Value v = new Value(i, null);
            ring[(int) (i & 1023)] = v;
            sum += v.a & 1;
            if ((i & 4095) == 0) {
                names.add(("name" + i).intern());
                try {
                    throw new IllegalStateException("at " + i);
                } catch (IllegalStateException e) {
                    sum += e.getMessage().length();
                }
            }
        }
        long t2 = System.nanoTime();
        System.out.println("structs=" + kept.size() + " build_ms=" + (t1 - t0) / 1_000_000 + " churn_ms=" + (t2 - t1) / 1_000_000
                + " ns_per_garbage_alloc=" + String.format("%.3f", (t2 - t1) / (double) garbage)
                + " names=" + names.size() + " checksum=" + sum);
    }
}

import java.util.HashMap;

// GC behaviour with a large live set. Usage: LiveSet <entries> <garbage> [static]
// Builds a HashMap<Integer, Value> with <entries> entries that stays live,
// then allocates <garbage> short-lived objects (each kept for 1024 iterations
// in a ring). Every 64th iteration replaces one map value, so old objects get
// references to young ones (card marking / remembered-set work). With
// "static" the map is not changed while garbage is made: what a young
// collection costs with a large live set and almost no dirty cards.
public class LiveSet {
    static final class Value {
        long a;
        Object b;
        Value(long a, Object b) { this.a = a; this.b = b; }
    }

    public static void main(String[] args) {
        int entries = args.length > 0 ? Integer.parseInt(args[0]) : 1_000_000;
        long garbage = args.length > 1 ? Long.parseLong(args[1]) : 100_000_000L;
        boolean update = args.length <= 2 || !args[2].equals("static");
        long t0 = System.nanoTime();
        HashMap<Integer, Value> map = new HashMap<>();
        for (int i = 0; i < entries; i++) {
            map.put(i, new Value(i, null));
        }
        long t1 = System.nanoTime();
        Object[] ring = new Object[1024];
        long sum = 0;
        for (long i = 0; i < garbage; i++) {
            Value v = new Value(i, null);
            ring[(int) (i & 1023)] = v;
            if (update && (i & 63) == 0) {
                map.put((int) ((i >>> 6) % entries), v);
            }
            sum += v.a & 1;
        }
        long t2 = System.nanoTime();
        Runtime rt = Runtime.getRuntime();
        System.gc();
        long used = rt.totalMemory() - rt.freeMemory();
        System.out.println("entries=" + map.size() + " build_ms=" + (t1 - t0) / 1_000_000 + " churn_ms=" + (t2 - t1) / 1_000_000
                + " ns_per_garbage_alloc=" + String.format("%.3f", (t2 - t1) / (double) garbage)
                + " used_after_gc_mb=" + String.format("%.1f", used / 1048576.0) + " checksum=" + sum);
    }
}

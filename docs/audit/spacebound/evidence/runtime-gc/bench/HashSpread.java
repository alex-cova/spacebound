import java.util.*;

public class HashSpread {
    public static void main(String[] args) {
        int n = Integer.parseInt(args[0]);
        int rounds = Integer.parseInt(args[1]);
        Object[] keys = new Object[n];
        for (int i = 0; i < n; i++) keys[i] = new Object();
        // Buckets that HashMap would use for these keys in a table of 2n.
        int table = Integer.highestOneBit(n * 2 - 1) << 1;
        Set<Integer> buckets = new HashSet<>();
        for (Object k : keys) { int h = k.hashCode(); buckets.add((h ^ (h >>> 16)) & (table - 1)); }
        // Lookups in a random order.
        int[] order = new int[n];
        for (int i = 0; i < n; i++) order[i] = i;
        Random random = new Random(42);
        for (int i = n - 1; i > 0; i--) { int j = random.nextInt(i + 1); int t = order[i]; order[i] = order[j]; order[j] = t; }
        HashMap<Object, Integer> map = new HashMap<>();
        for (int i = 0; i < n; i++) map.put(keys[i], i);
        IdentityHashMap<Object, Integer> identity = new IdentityHashMap<>();
        for (int i = 0; i < n; i++) identity.put(keys[i], i);
        long best = Long.MAX_VALUE, bestIdentity = Long.MAX_VALUE, sum = 0;
        for (int r = 0; r < rounds; r++) {
            long t = System.nanoTime();
            for (int i : order) sum += map.get(keys[i]);
            best = Math.min(best, System.nanoTime() - t);
            t = System.nanoTime();
            for (int i : order) sum += identity.get(keys[i]);
            bestIdentity = Math.min(bestIdentity, System.nanoTime() - t);
        }
        System.out.println("sum " + sum);
        System.err.printf("n=%d buckets_used=%d/%d random_get_ns hashmap=%.1f identityhashmap=%.1f%n",
            n, buckets.size(), table, best / (double) n, bestIdentity / (double) n);
    }
}

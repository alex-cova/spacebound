import java.util.*;

/// Identity hash codes: spread over the low bits that HashMap and
/// IdentityHashMap index with, stable while the collector moves objects,
/// and never negative, as on HotSpot.
public class IdentityHashes {
    enum Color { RED, GREEN, BLUE, CYAN, MAGENTA, YELLOW, BLACK, WHITE }

    public static void main(String[] args) {
        Object[] keep = new Object[4096];
        Set<Integer> low = new HashSet<>();
        for (int i = 0; i < keep.length; i++) {
            keep[i] = new Object();
            low.add(System.identityHashCode(keep[i]) & 15);
        }
        System.out.println("low 4 bits " + (low.size() >= 12 ? "spread" : "clustered in " + low.size() + " of 16"));

        // A HashMap with a table of 8192 uses most of its buckets for 4096 fresh keys.
        Set<Integer> buckets = new HashSet<>();
        for (Object key : keep) {
            int h = key.hashCode();
            buckets.add((h ^ (h >>> 16)) & 8191);
        }
        System.out.println("buckets " + (buckets.size() > 2048 ? "most used" : "few used: " + buckets.size()));

        int[] before = new int[keep.length];
        for (int i = 0; i < keep.length; i++) before[i] = keep[i].hashCode();
        List<byte[]> churn = new ArrayList<>();
        for (int i = 0; i < 20000; i++) {
            churn.add(new byte[256]);
            if (churn.size() > 500) churn.clear();
        }
        boolean stable = true, nonNegative = true;
        for (int i = 0; i < keep.length; i++) {
            stable &= before[i] == keep[i].hashCode() && before[i] == System.identityHashCode(keep[i]);
            nonNegative &= before[i] >= 0;
        }
        System.out.println("stable " + stable + ", nonnegative " + nonNegative);

        HashMap<Object, Integer> map = new HashMap<>();
        IdentityHashMap<Object, Integer> identity = new IdentityHashMap<>();
        for (int i = 0; i < keep.length; i++) {
            map.put(keep[i], i);
            identity.put(keep[i], i);
        }
        long sum = 0;
        for (int i = 0; i < keep.length; i++) sum += map.get(keep[i]) + identity.get(keep[i]);
        System.out.println("maps " + map.size() + " " + identity.size() + " " + sum);

        HashMap<Color, Integer> colors = new HashMap<>();
        for (Color c : Color.values()) colors.put(c, c.ordinal());
        int found = 0;
        for (Color c : Color.values()) found += colors.get(c) == c.ordinal() ? 1 : 0;
        System.out.println("enum keys " + found);
        System.out.println("class keys " + new HashSet<>(List.of(String.class, Integer.class, Object.class, Color.class)).size());
    }
}

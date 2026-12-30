import java.lang.ref.Reference;
import java.lang.ref.ReferenceQueue;
import java.lang.ref.SoftReference;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.TimeUnit;

// Run with SPACEBOUND_MAX_HEAP=64M, java -Xmx64m. Soft references survive
// collections while memory is plentiful, and a cache of them gives its memory
// back before the program would run out.
public class SoftCache {
    public static void main(String[] args) throws Exception {
        byte[] held = new byte[1 << 20];
        held[0] = 42;
        SoftReference<byte[]> strong = new SoftReference<>(held);
        SoftReference<byte[]> idle = new SoftReference<>(new byte[1 << 20]);
        System.gc();
        System.out.println("kept by gc " + (idle.get() != null) + " " + (strong.get() != null));

        ReferenceQueue<byte[]> queue = new ReferenceQueue<>();
        List<SoftReference<byte[]>> cache = new ArrayList<>();
        for (int i = 0; i < 300; i++) {
            byte[] value = new byte[1 << 20];
            value[i % value.length] = (byte) i;
            cache.add(new SoftReference<>(value, queue));
        }
        int cleared = 0;
        int intact = 0;
        for (int i = 0; i < cache.size(); i++) {
            byte[] value = cache.get(i).get();
            if (value == null) {
                cleared++;
            } else if (value[i % value.length] == (byte) i) {
                intact++;
            }
        }
        System.out.println("no OutOfMemoryError, cleared some " + (cleared > 0)
                + ", all " + cache.size() + " accounted " + (cleared + intact == cache.size()));
        System.out.println("strongly held kept " + (strong.get() == held) + " " + held[0]);
        Reference<? extends byte[]> first = queue.remove(TimeUnit.SECONDS.toMillis(10));
        System.out.println("enqueued " + (first != null && first.get() == null));
        // Memory comes back: the cache can fill again.
        cache.clear();
        for (int i = 0; i < 40; i++) {
            cache.add(new SoftReference<>(new byte[1 << 20]));
        }
        int live = 0;
        for (SoftReference<byte[]> ref : cache) {
            live += ref.get() != null ? 1 : 0;
        }
        System.out.println("refilled " + (live > 0));
    }
}

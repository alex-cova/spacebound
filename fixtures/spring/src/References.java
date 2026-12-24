import java.lang.ref.PhantomReference;
import java.lang.ref.Reference;
import java.lang.ref.ReferenceQueue;
import java.lang.ref.SoftReference;
import java.lang.ref.WeakReference;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.WeakHashMap;

/** Weak references are cleared and enqueued once nothing else holds them. */
public class References {
    static final int COUNT = 200;

    /** Carries its key, the way caches find the entry to drop. */
    static class KeyedReference extends WeakReference<Object> {
        final int key;
        Object referent = "own field";

        KeyedReference(int key, Object value, ReferenceQueue<Object> queue) {
            super(value, queue);
            this.key = key;
        }
    }

    static class Payload {
        final int[] data = new int[64];
        final int id;

        Payload(int id) {
            this.id = id;
        }
    }

    static List<Payload> kept = new ArrayList<>();

    static List<KeyedReference> fill(ReferenceQueue<Object> queue) {
        List<KeyedReference> references = new ArrayList<>();
        for (int i = 0; i < COUNT; i++) {
            Payload payload = new Payload(i);
            if (i % 10 == 0) kept.add(payload);
            references.add(new KeyedReference(i, payload, queue));
        }
        return references;
    }

    static int cleared(List<? extends Reference<?>> references) {
        int count = 0;
        for (Reference<?> reference : references) {
            if (reference.get() == null) count++;
        }
        return count;
    }

    static void collect() {
        for (int i = 0; i < 3; i++) {
            System.gc();
            try {
                Thread.sleep(20);
            } catch (InterruptedException e) {
                throw new IllegalStateException(e);
            }
        }
    }

    static void weak() {
        ReferenceQueue<Object> queue = new ReferenceQueue<>();
        System.out.println("empty queue: " + queue.poll());
        List<KeyedReference> references = fill(queue);
        collect();
        // A stale stack word may keep a few objects for longer.
        int cleared = cleared(references);
        System.out.println("most cleared: " + (cleared >= COUNT * 9 / 10 - 5));
        boolean intact = true;
        for (Payload payload : kept) {
            KeyedReference reference = references.get(payload.id);
            intact &= reference.get() == payload && reference.refersTo(payload) && !reference.isEnqueued();
        }
        System.out.println("kept ones intact: " + intact + " " + kept.size());
        Set<Integer> keys = new HashSet<>();
        boolean once = true;
        Reference<?> next;
        while ((next = queue.poll()) != null) {
            KeyedReference reference = (KeyedReference) next;
            if (reference.get() != null || !reference.referent.equals("own field")) System.out.println("bad");
            once &= keys.add(reference.key);
        }
        System.out.println("each enqueued once: " + (once && keys.size() >= cleared));
        System.out.println("drained: " + queue.poll());
    }

    static void byHand() {
        ReferenceQueue<Object> queue = new ReferenceQueue<>();
        Object value = "value";
        WeakReference<Object> weak = new WeakReference<>(value, queue);
        System.out.println(weak.get() + " " + weak.refersTo(value) + " " + weak.refersTo(null));
        System.out.println(weak.enqueue() + " " + weak.isEnqueued() + " " + weak.enqueue());
        System.out.println((queue.poll() == weak) + " " + weak.get() + " " + weak.isEnqueued());
        WeakReference<Object> plain = new WeakReference<>(value);
        plain.clear();
        System.out.println(plain.get() + " " + plain.enqueue());
        SoftReference<Object> soft = new SoftReference<>(new Payload(7));
        PhantomReference<Object> phantom = new PhantomReference<>(value, queue);
        collect();
        System.out.println(((Payload) soft.get()).id + " " + phantom.get());
        soft.clear();
        System.out.println(soft.get());
    }

    static Map<Payload, String> cache() {
        Map<Payload, String> map = new WeakHashMap<>();
        for (int i = 0; i < COUNT; i++) map.put(new Payload(i), "v" + i);
        for (Payload payload : kept) map.put(payload, "kept" + payload.id);
        return map;
    }

    static void weakMap() {
        Map<Payload, String> map = cache();
        collect();
        System.out.println("map shrank: " + (map.size() >= kept.size() && map.size() < kept.size() + 6));
        System.out.println(map.get(kept.get(3)) + " " + map.containsKey(new Payload(1)));
        map.remove(kept.get(3));
        System.out.println(map.get(kept.get(3)));
    }

    public static void main(String[] args) {
        weak();
        byHand();
        weakMap();
    }
}

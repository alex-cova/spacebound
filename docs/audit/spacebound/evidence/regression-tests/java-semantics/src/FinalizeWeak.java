// finalize() and references cleared by System.gc(): a WeakReference to an ordinary
// object and to one with finalize(), ReferenceQueue, SoftReference kept without
// memory pressure, PhantomReference after finalization, resurrection (finalize
// runs once), WeakHashMap, Cleaner, and finalize() on objects made by clone and
// reflection. Objects are made in helper methods so no local keeps them.
import java.lang.ref.*;
import java.util.*;
import java.util.concurrent.atomic.*;

public class FinalizeWeak {
    static final AtomicInteger finalized = new AtomicInteger();
    static final AtomicInteger copies = new AtomicInteger();
    static volatile Object resurrected;
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    static class Plain { final int[] data = new int[100]; }
    static class Finalizable {
        final int id;
        Finalizable(int id) { this.id = id; }
        @SuppressWarnings({"removal", "deprecation"})
        @Override protected void finalize() throws Throwable {
            finalized.incrementAndGet();
            if (id == 2) resurrected = this;
            if (id == 3) throw new RuntimeException("ignored");
        }
    }
    public static class Copy implements Cloneable {
        @SuppressWarnings({"removal", "deprecation"})
        @Override protected void finalize() { copies.incrementAndGet(); }
        public Copy() { }
        Copy dup() throws CloneNotSupportedException { return (Copy) clone(); }
    }

    static WeakReference<Object> weakPlain(ReferenceQueue<Object> q) { return new WeakReference<>(new Plain(), q); }
    static WeakReference<Object> weakFinal(int id, ReferenceQueue<Object> q) { return new WeakReference<>(new Finalizable(id), q); }
    static PhantomReference<Object> phantomFinal(ReferenceQueue<Object> q) { return new PhantomReference<>(new Finalizable(4), q); }
    static SoftReference<Object> soft() { return new SoftReference<>(new Plain()); }
    static void putWeak(Map<Object, String> m) { m.put(new Plain(), "gone"); }
    static void register(Cleaner c, AtomicInteger ran) { c.register(new Plain(), ran::incrementAndGet); }
    static void makeCopies() throws Exception {
        Copy a = new Copy();
        a.dup();
        Copy.class.getConstructor().newInstance();
    }

    static int clobber(int depth) { long a = depth, b = depth * 31L; return depth == 0 ? (int) (a ^ b) & 0 : clobber(depth - 1) + (int) (a + b) * 0; }

    static boolean await(java.util.function.BooleanSupplier done) throws InterruptedException {
        for (int i = 0; i < 300 && !done.getAsBoolean(); i++) {
            clobber(200);
            System.gc();
            Thread.sleep(10);
        }
        return done.getAsBoolean();
    }

    public static void main(String[] args) throws Exception {
        ReferenceQueue<Object> q = new ReferenceQueue<>();
        WeakReference<Object> plain = weakPlain(q);
        WeakReference<Object> fin = weakFinal(1, q);
        SoftReference<Object> soft = soft();
        clobber(200);
        System.gc();
        p("weak plain cleared by gc", plain.get() == null);
        p("weak finalizable cleared by gc", fin.get() == null);
        Reference<?> first = q.remove(2000), second = q.remove(2000);
        p("both enqueued", first != null && second != null);
        p("soft kept", soft.get() != null);
        p("finalize ran", await(() -> finalized.get() == 1) + " " + finalized.get());

        WeakReference<Object> res = weakFinal(2, q);
        p("resurrecting finalize ran", await(() -> resurrected != null));
        p("weak cleared though resurrected", res.get() == null);
        p("resurrected object", ((Finalizable) resurrected).id);
        resurrected = null;
        int before = finalized.get();
        for (int i = 0; i < 5; i++) { clobber(200); System.gc(); Thread.sleep(10); }
        p("finalize only once", finalized.get() == before);

        weakFinal(3, q);
        p("throwing finalize", await(() -> finalized.get() == before + 1));

        ReferenceQueue<Object> pq = new ReferenceQueue<>();
        PhantomReference<Object> ph = phantomFinal(pq);
        Reference<?>[] got = new Reference<?>[1];
        p("phantom enqueued", await(() -> { if (got[0] == null) got[0] = pq.poll(); return got[0] != null; }) + " " + (got[0] == ph) + " " + ph.get());
        p("finalized before phantom", finalized.get() == before + 2);

        Map<Object, String> map = new WeakHashMap<>();
        putWeak(map);
        p("weak map emptied", await(() -> map.size() == 0));

        AtomicInteger cleaned = new AtomicInteger();
        register(Cleaner.create(), cleaned);
        p("cleaner ran", await(() -> cleaned.get() == 1));

        WeakReference<String> interned = new WeakReference<>("literal".intern());
        System.gc();
        p("literal stays", interned.get() != null);

        makeCopies();
        await(() -> copies.get() == 3);
        p("finalize on new, clone, reflective", copies.get());
        p("soft still kept", soft.get() != null);
    }
}

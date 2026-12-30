// A WeakReference to an object with finalize() is cleared by the collection that
// finds it unreachable, before finalization (java.lang.ref package docs).
import java.lang.ref.*;

public class WeakRefToFinalizable {
    static volatile boolean done;
    static volatile Object kept;

    static class F {
        @SuppressWarnings({"removal", "deprecation"})
        @Override protected void finalize() { kept = this; done = true; }
    }
    static class P { }

    static WeakReference<Object> ref(boolean finalizable) { return new WeakReference<>(finalizable ? new F() : new P()); }
    static int clobber(int depth) { return depth == 0 ? 0 : clobber(depth - 1) * 0; }

    public static void main(String[] args) throws Exception {
        WeakReference<Object> plain = ref(false);
        WeakReference<Object> fin = ref(true);
        clobber(500);
        System.gc();
        System.out.println("plain cleared " + (plain.get() == null));
        System.out.println("finalizable cleared " + (fin.get() == null));
        for (int i = 0; i < 300 && !done; i++) { System.gc(); Thread.sleep(10); }
        System.out.println("finalized " + done);
        System.out.println("cleared after finalize " + (fin.get() == null));
        System.gc();
        System.out.println("cleared after another gc " + (fin.get() == null));
        kept = null;
        clobber(500);
        for (int i = 0; i < 5; i++) { System.gc(); Thread.sleep(10); }
        System.out.println("cleared after dropping the resurrected object " + (fin.get() == null));
    }
}

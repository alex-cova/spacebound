// run-timeout: 120
// Deep recursion: StackOverflowError from plain, tail, interface, lambda and
// synchronized recursion, on the main and other threads, repeated after catching;
// a self-containing list's hashCode and self-containing array's deepToString (the
// deepEquals crash is in ArraysDeepEqualsCycle); a
// thread with a large requested stack recursing deeply; monitors released.
import java.util.*;
import java.util.function.*;

public class DeepRecursion {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static int count;
    static final Object LOCK = new Object();

    static void tail(int n) { count++; tail(n + 1); }
    static int plain(int n) { return plain(n + 1) + 1; }
    static long tailValue(long n) { return n < 0 ? n : tailValue(n + 1); }
    interface R { int f(int n); }
    static final class Impl implements R { R next = this; public int f(int n) { return next.f(n + 1) + 1; } }
    static void lockRec(int n) { synchronized (LOCK) { lockRec(n + 1); } }
    static synchronized void syncRec(int n) { syncRec(n + 1); }
    static IntUnaryOperator op;
    static { op = n -> op.applyAsInt(n + 1); }
    static void mutualA(int n) { mutualB(n + 1); }
    static void mutualB(int n) { mutualA(n + 1); }

    static String soe(Runnable r) {
        try { r.run(); return "returned"; }
        catch (StackOverflowError e) { return "StackOverflowError"; }
        catch (Throwable t) { return t.getClass().getName(); }
    }

    static int depthFixed(int n) { return n == 0 ? 0 : depthFixed(n - 1) + 1; }

    static void all(String where) {
        count = 0;
        p(where + " tail", soe(() -> tail(0)) + " " + (count > 1000));
        p(where + " plain", soe(() -> plain(0)));
        p(where + " tail value", soe(() -> tailValue(0)));
        p(where + " interface", soe(() -> new Impl().f(0)));
        p(where + " lambda", soe(() -> op.applyAsInt(0)));
        p(where + " mutual", soe(() -> mutualA(0)));
        p(where + " synchronized block", soe(() -> lockRec(0)) + " held=" + Thread.holdsLock(LOCK));
        p(where + " synchronized method", soe(() -> syncRec(0)) + " held=" + Thread.holdsLock(DeepRecursion.class));
        List<Object> self = new ArrayList<>();
        self.add(self);
        p(where + " self list hashCode", soe(() -> self.hashCode()));
        p(where + " self list toString", self.toString());
        Object[] a = new Object[1];
        a[0] = a;
        p(where + " deepToString cycle", Arrays.deepToString(a));
        p(where + " after", depthFixed(2000));
    }

    public static void main(String[] args) throws Exception {
        for (int i = 0; i < 2; i++) all("main" + i);
        Thread t = new Thread(() -> all("thread"));
        t.start();
        t.join();
        Thread small = new Thread(null, () -> p("small stack", soe(() -> plain(0))), "small", 64 * 1024);
        small.start();
        small.join();
        Thread big = new Thread(null, () -> p("big stack depth", soe(() -> p("depth", depthFixed(1_000_000)))), "big", 1L << 30);
        big.start();
        big.join();
        for (int i = 0; i < 20; i++) {
            Thread w = new Thread(() -> { if (!soe(() -> plain(0)).equals("StackOverflowError")) p("bad", "thread soe"); });
            w.start();
            w.join();
        }
        p("threads", "done");
    }
}

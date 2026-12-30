// sb-flags: --reflection=full
// Concurrent and reflective class initialization (JVMS 5.5): exactly once under
// contention, waiters see the finished class, a failed initialization gives one
// ExceptionInInitializerError and NoClassDefFoundError to the waiters, the class
// monitor is not the initialization lock, superclass/subclass recursion, private
// interface methods, and initialization caused by reflection.
import java.lang.reflect.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;

public class InitConcurrent {
    static final AtomicInteger inits = new AtomicInteger();
    static final CountDownLatch gate = new CountDownLatch(1);
    static final CountDownLatch monitorTaken = new CountDownLatch(1);
    static final StringBuffer log = new StringBuffer();
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    static class Slow {
        static final int[] TABLE;
        static {
            inits.incrementAndGet();
            try { Thread.sleep(60); } catch (InterruptedException e) { throw new AssertionError(e); }
            TABLE = new int[1000];
            for (int i = 0; i < TABLE.length; i++) TABLE[i] = i * 3;
        }
        static int get(int i) { return TABLE[i]; }
    }

    static class Broken {
        static int v;
        static {
            inits.incrementAndGet();
            try { Thread.sleep(60); } catch (InterruptedException e) { throw new AssertionError(e); }
            if (v == 0) throw new IllegalStateException("broken");
        }
        static void touch() { }
    }

    static class Monitored {
        static int v;
        static {
            gate.countDown();
            try {
                if (!monitorTaken.await(5, TimeUnit.SECONDS)) log.append("monitor not taken during init; ");
            } catch (InterruptedException e) { throw new AssertionError(e); }
            v = 7;
        }
    }

    static class Base { static String who; static { who = "Base sees Derived.x=" + Derived.x; } }
    static class Derived extends Base { static int x = 5; static String seen = Base.who; }

    interface PrivateOnly { Object MARK = mark("PrivateOnly"); private void hidden() { } }
    interface NoMethods { Object MARK = mark("NoMethods"); }
    interface Defaulted { Object MARK = mark("Defaulted"); default void d() { } }
    interface Parent1 { Object MARK = mark("Parent1"); default void p() { } }
    interface Child1 extends Parent1 { Object MARK = mark("Child1"); default void c() { } }
    interface Second { Object MARK = mark("Second"); default void s() { } }
    static class Impl implements PrivateOnly, NoMethods, Child1, Defaulted, Second { static { log.append("Impl "); } }
    static Object mark(String s) { log.append(s).append(' '); return s; }

    public static class ByInvoke { static { log.append("ByInvoke.<clinit> "); } public static int f() { return 1; } }
    public static class ByGet { public static int F; static { log.append("ByGet.<clinit> "); F = 2; } }
    public static class BySet { public static int F; static { log.append("BySet.<clinit> "); F = 3; } }
    public static class ByNew { static { log.append("ByNew.<clinit> "); } public ByNew() { log.append("ByNew() "); } }
    public static class ByReflectFail { static int v; static { if (v == 0) throw new IllegalStateException("reflective fail"); } public static void f() { } }
    public static class Untouched { static { log.append("Untouched.<clinit> (wrong) "); } public static void f() { } public static int X; }

    static List<String> race(int threads, Callable<String> body) throws Exception {
        CyclicBarrier start = new CyclicBarrier(threads);
        String[] out = new String[threads];
        Thread[] ts = new Thread[threads];
        for (int i = 0; i < threads; i++) {
            final int id = i;
            ts[i] = new Thread(() -> {
                try { start.await(); out[id] = body.call(); }
                catch (Throwable t) { out[id] = t.getClass().getSimpleName() + (t.getCause() != null ? " <- " + t.getCause().getClass().getSimpleName() : ""); }
            });
            ts[i].start();
        }
        for (Thread t : ts) t.join();
        List<String> l = new ArrayList<>(Arrays.asList(out));
        Collections.sort(l);
        return l;
    }

    public static void main(String[] args) throws Exception {
        p("race slow init", race(8, () -> "" + (Slow.get(999) + Slow.TABLE.length)));
        p("inits after slow", inits.getAndSet(0));
        List<String> broken = race(6, () -> { Broken.touch(); return "no error"; });
        p("race failing init", broken);
        p("inits after broken", inits.getAndSet(0));
        try { Broken.touch(); } catch (NoClassDefFoundError e) { p("after failed race", e.getMessage() + " cause=" + (e.getCause() == null ? null : e.getCause().getClass().getSimpleName())); }

        Thread other = new Thread(() -> {
            try { gate.await(); } catch (InterruptedException e) { return; }
            synchronized (Monitored.class) { monitorTaken.countDown(); }
        });
        other.start();
        p("class monitor independent of init", Monitored.v);
        other.join();
        p("monitor log", "[" + log + "]");
        log.setLength(0);

        p("recursion", Derived.seen + " / " + Base.who);

        new Impl();
        p("interface init order", log.toString().trim());
        log.setLength(0);

        Class<?> u = Untouched.class;
        u.getDeclaredMethods();
        u.getDeclaredField("X");
        p("lookup does not init", "[" + log + "]");
        p("invoke", ByInvoke.class.getMethod("f").invoke(null) + " " + log.toString().trim());
        log.setLength(0);
        p("field get", ByGet.class.getField("F").get(null) + " " + log.toString().trim());
        log.setLength(0);
        BySet.class.getField("F").setInt(null, 9);
        p("field set", BySet.F + " " + log.toString().trim());
        log.setLength(0);
        ByNew.class.getConstructor().newInstance();
        p("newInstance", log.toString().trim());
        log.setLength(0);
        for (int i = 0; i < 2; i++) {
            try {
                ByReflectFail.class.getMethod("f").invoke(null);
                p("reflective failing init", "no exception");
            } catch (Throwable t) {
                p("reflective failing init", t.getClass().getName() + " <- " + (t.getCause() == null ? null : t.getCause().getClass().getName()));
            }
        }
    }
}

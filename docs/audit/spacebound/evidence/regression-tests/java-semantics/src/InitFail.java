// Failed class initialization: ExceptionInInitializerError on first use, then
// NoClassDefFoundError "Could not initialize class" (with its JDK 21 cause) on later uses
// through every kind of access; an Error thrown by <clinit> is not wrapped; a
// subclass of a failed class; initialization failure in another thread; static init
// that catches its own exception.
public class InitFail {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static void show(String label, Throwable t) {
        p(label, t);
        p(label + " message", t.getMessage());
        Throwable c = t.getCause();
        p(label + " cause", c);
        if (c != null) p(label + " cause.cause", c.getCause());
    }

    public static void main(String[] args) throws Exception {
        try { System.out.println(Bad.v); } catch (Throwable t) { show("first getstatic", t); }
        try { System.out.println(Bad.v); } catch (Throwable t) { show("second getstatic", t); }
        try { Bad.m(); } catch (Throwable t) { show("invokestatic", t); }
        try { new Bad(); } catch (Throwable t) { show("new", t); }
        try { Bad.v = 3; } catch (Throwable t) { show("putstatic", t); }
        try { Object[] a = new Bad[1]; p("array of failed class ok", a.length); } catch (Throwable t) { show("anewarray", t); }
        try { p("class literal ok", Bad.class.getName()); } catch (Throwable t) { show("ldc class", t); }
        try { Class.forName("Bad"); } catch (Throwable t) { show("forName", t); }
        try { new BadChild(); } catch (Throwable t) { show("subclass", t); }
        try { System.out.println(ErrInit.v); } catch (Throwable t) { show("error first", t); }
        try { System.out.println(ErrInit.v); } catch (Throwable t) { show("error second", t); }
        try { System.out.println(NpeInit.v); } catch (Throwable t) { show("npe init", t); }
        Thread th = new Thread(() -> {
            try { System.out.println(OtherThread.v); } catch (Throwable t) { show("thread first", t); }
        }, "worker-1");
        th.start();
        th.join();
        try { System.out.println(OtherThread.v); } catch (Throwable t) { show("main after thread", t); }
        p("self-catching init", SelfCatch.v);
        try { System.out.println(CheckedViaSneaky.v); } catch (Throwable t) { show("checked", t); }
        ExceptionInInitializerError e = new ExceptionInInitializerError("custom");
        p("EIIE ctor", e + " " + e.getCause() + " " + e.getException());
        ExceptionInInitializerError e2 = new ExceptionInInitializerError(new IllegalStateException("inner"));
        p("EIIE wrap", e2 + " | " + e2.getMessage() + " | " + e2.getCause() + " | " + (e2.getException() == e2.getCause()));
    }
}

class Bad {
    static int v = boom();
    static int boom() { if (v == 0) throw new IllegalStateException("boom in Bad"); return 1; }
    static void m() { }
}
class BadChild extends Bad { }
class ErrInit {
    static int v;
    static { if (v == 0) throw new AssertionError("error in clinit"); }
}
class NpeInit {
    static String s;
    static int v = s.length();
}
class OtherThread {
    static int v;
    static { if (v == 0) throw new UnsupportedOperationException("failed in worker"); }
}
class SelfCatch {
    static int v;
    static { try { Object o = null; o.hashCode(); } catch (NullPointerException e) { v = 42; } }
}
class CheckedViaSneaky {
    static int v;
    static { if (v == 0) InitFail2.sneaky(new java.io.IOException("checked in clinit")); }
}
class InitFail2 {
    @SuppressWarnings("unchecked")
    static <T extends Throwable> void sneaky(Throwable t) throws T { throw (T) t; }
}

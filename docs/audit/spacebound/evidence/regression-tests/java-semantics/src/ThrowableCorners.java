// Throwable printing corners: overridden toString/getLocalizedMessage/
// fillInStackTrace/getCause, non-writable stack traces, cause and suppressed cycles
// ("[CIRCULAR REFERENCE: ...]"), nested suppressed with causes, printStackTrace
// into a PrintWriter, and an uncaught custom exception on stderr.
import java.io.*;

public class ThrowableCorners {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static class Named extends RuntimeException {
        Named(String m) { super(m); }
        @Override public String toString() { return "Named<" + getMessage() + ">"; }
    }
    static class Localized extends Exception { @Override public String getLocalizedMessage() { return "localized"; } @Override public String getMessage() { return "plain"; } }
    static class NoTrace extends RuntimeException { @Override public synchronized Throwable fillInStackTrace() { return this; } }
    static class Frozen extends RuntimeException { Frozen() { super("frozen", null, false, false); } }
    static class OwnCause extends RuntimeException { final Throwable c; OwnCause(Throwable c) { super("own"); this.c = c; } @Override public synchronized Throwable getCause() { return c; } }

    static String print(Throwable t) {
        StringWriter w = new StringWriter();
        t.printStackTrace(new PrintWriter(w, true));
        return w.toString();
    }
    static Throwable make(int depth) { return depth == 0 ? new Named("deep") : make(depth - 1); }

    public static void main(String[] args) {
        p("named", print(make(3)));
        p("localized", print(new Localized()) + "|" + new Localized());
        p("no trace", print(new NoTrace()) + new NoTrace().getStackTrace().length);
        Frozen f = new Frozen();
        f.addSuppressed(new Error());
        p("frozen", print(f) + f.getStackTrace().length + " " + f.getSuppressed().length);
        RuntimeException a = new RuntimeException("a"), b = new RuntimeException("b", a);
        a.initCause(b);
        p("cause cycle", print(a));
        Exception s = new Exception("self");
        Exception t = new Exception("other", s);
        s.addSuppressed(t);
        p("suppressed cycle", print(s));
        Exception top = new Exception("top", new IllegalStateException("middle", new OwnCause(new Named("bottom"))));
        Exception sup = new Exception("sup", new Named("sup cause"));
        sup.addSuppressed(new Named("sup sup"));
        top.addSuppressed(sup);
        p("nested", print(top));
        Throwable nullMessage = new Throwable((String) null);
        p("null message", nullMessage.toString() + "|" + nullMessage.getMessage() + "|" + new Throwable((Throwable) null));
        p("cause ctor message", new RuntimeException(new Named("x")).getMessage());
        StackTraceElement[] st = {new StackTraceElement("a.B", "c", "B.java", 3), new StackTraceElement("d.E", "f", null, -2), new StackTraceElement("loader", "mod", "1.0", "g.H", "i", "H.java", -1)};
        Exception custom = new Exception("custom trace");
        custom.setStackTrace(st);
        p("custom", print(custom));
        p("elements", st[0] + " / " + st[1] + " / " + st[2] + " " + st[1].isNativeMethod());
        try { custom.addSuppressed(null); } catch (NullPointerException e) { p("add null", e.getMessage()); }
        try { new Exception("x", new Error()).initCause(null); } catch (IllegalStateException e) { p("initCause twice", e.getMessage()); }
        throw new Named("uncaught from main");
    }
}

// Exceptions: propagation, catch order, multi-catch, finally overriding return,
// break and continue, nested try/finally, rethrow, try-with-resources with suppressed
// exceptions and close order, custom exceptions, causes, messages, toString,
// getLocalizedMessage, initCause rules, addSuppressed rules, StackOverflowError.
import java.io.*;
import java.util.*;

public class Exceptions1 {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static StringBuilder log = new StringBuilder();

    static class MyEx extends Exception {
        final int code;
        MyEx(String m, int code) { super(m); this.code = code; }
        MyEx(String m, Throwable cause) { super(m, cause); this.code = -1; }
        @Override public String getLocalizedMessage() { return "localized(" + getMessage() + ")"; }
    }
    static class NoMsg extends RuntimeException { }
    static class Quiet extends RuntimeException {
        Quiet() { super("quiet", null, false, false); }
    }
    static class Res implements AutoCloseable {
        final String name; final boolean failClose;
        Res(String name, boolean failClose) { this.name = name; this.failClose = failClose; log.append("open " + name + ";"); }
        @Override public void close() throws IOException {
            log.append("close " + name + ";");
            if (failClose) throw new IOException("close failed: " + name);
        }
    }

    @SuppressWarnings("finally")
    static int finallyReturn() { try { return 1; } finally { return 2; } }
    @SuppressWarnings("finally")
    static int finallyOverridesThrow() { try { throw new RuntimeException("lost"); } finally { return 3; } }
    static int finallyNoOverride() { int x = 1; try { return x; } finally { x = 99; log.append("finally ran x=" + x + ";"); } }
    static String finallyBreak() {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < 5; i++) {
            try {
                if (i == 1) continue;
                if (i == 3) break;
                sb.append("body").append(i).append(' ');
            } finally {
                sb.append("fin").append(i).append(' ');
            }
        }
        return sb.toString();
    }
    @SuppressWarnings("finally")
    static String finallyBreakSwallows() {
        String r = "start";
        while (true) {
            try { throw new IllegalStateException("swallowed"); } finally { r = "swallowed by break"; break; }
        }
        return r;
    }
    static String nested() {
        StringBuilder sb = new StringBuilder();
        try {
            try {
                try { throw new IllegalArgumentException("inner"); }
                finally { sb.append("f1 "); }
            } catch (IllegalStateException e) { sb.append("wrong catch "); }
            finally { sb.append("f2 "); }
        } catch (RuntimeException e) { sb.append("outer caught ").append(e.getMessage()).append(' '); }
        finally { sb.append("f3"); }
        return sb.toString();
    }
    static void rethrow(int kind) throws IOException {
        try {
            if (kind == 0) throw new FileNotFoundException("fnf");
            if (kind == 1) throw new EOFException("eof");
        } catch (final Exception e) {
            log.append("rethrowing " + e.getClass().getSimpleName() + ";");
            throw e;
        }
    }
    static int depth;
    static void recurse() { depth++; recurse(); }
    static int depthWithLocals(int n) { long a = n, b = n * 2L, c = a ^ b; return n <= 0 ? (int) c : depthWithLocals(n - 1) + 1; }

    public static void main(String[] args) throws Exception {
        p("finallyReturn", finallyReturn());
        p("finallyOverridesThrow", finallyOverridesThrow());
        p("finallyNoOverride", finallyNoOverride() + " " + log);
        log.setLength(0);
        p("finallyBreak", finallyBreak());
        p("finallyBreakSwallows", finallyBreakSwallows());
        p("nested", nested());
        for (int k = 0; k < 3; k++) {
            try { rethrow(k); p("rethrow " + k, "none"); }
            catch (FileNotFoundException e) { p("rethrow " + k, "FNF " + e.getMessage()); }
            catch (IOException e) { p("rethrow " + k, "IOE " + e); }
        }
        p("rethrow log", log);
        log.setLength(0);
        try { Object o = "x"; Integer i = (Integer) o; } catch (IllegalArgumentException | ClassCastException e) { p("multi-catch", e.getClass().getName()); }
        try { throw new MyEx("custom", 42); } catch (MyEx e) { p("custom", e + " | " + e.getMessage() + " | " + e.getLocalizedMessage() + " | " + e.code); }
        MyEx chained = new MyEx("outer", new IllegalStateException("root"));
        p("chained", chained.getCause() + " | " + chained);
        p("no message", new NoMsg() + " | " + new NoMsg().getMessage() + " | " + new RuntimeException((String) null) + " | " + new RuntimeException("") + " |");
        p("cause ctor", new RuntimeException(new IOException("io")) + " | " + new RuntimeException(new IOException("io")).getMessage() + " | " + new RuntimeException((Throwable) null).getMessage());
        p("Error/Exception", new Error("e") + " | " + new OutOfMemoryError() + " | " + new StackOverflowError("so") + " | " + new InternalError("ie", null));
        Throwable t = new Throwable("plain");
        try { t.initCause(t); } catch (IllegalArgumentException e) { p("initCause self", e.getMessage()); }
        t.initCause(new Exception("c1"));
        try { t.initCause(new Exception("c2")); } catch (IllegalStateException e) { p("initCause twice", e.getMessage()); }
        try { new RuntimeException("x", new Error()).initCause(null); } catch (IllegalStateException e) { p("initCause after ctor", e.getMessage()); }
        Exception sup = new Exception("main");
        sup.addSuppressed(new RuntimeException("s1"));
        sup.addSuppressed(new Error("s2"));
        try { sup.addSuppressed(sup); } catch (IllegalArgumentException e) { p("addSuppressed self", e.getMessage()); }
        try { sup.addSuppressed(null); } catch (NullPointerException e) { p("addSuppressed null", e.getMessage()); }
        p("suppressed", Arrays.toString(sup.getSuppressed()));
        Quiet q = new Quiet();
        q.addSuppressed(new RuntimeException("ignored"));
        p("suppression disabled", q.getSuppressed().length + " " + q.getStackTrace().length);

        try (Res a = new Res("a", true); Res b = new Res("b", true); Res c = new Res("c", false)) {
            log.append("body;");
            throw new IllegalStateException("body failed");
        } catch (Exception e) {
            p("twr", e + " suppressed=" + Arrays.toString(e.getSuppressed()));
        }
        p("twr log", log);
        log.setLength(0);
        try (Res a = new Res("a2", true)) {
            log.append("body ok;");
        } catch (IOException e) {
            p("twr close only", e.getMessage() + " suppressed=" + e.getSuppressed().length);
        }
        p("twr log2", log);
        log.setLength(0);
        try (Res a = null) { p("twr null resource", "body ran"); }
        try {
            try (Res a = new Res("a3", false); Res b = failOpen()) { log.append("never;"); }
        } catch (IllegalStateException e) { p("twr open failure", e.getMessage() + " " + log); }
        log.setLength(0);
        Res outer = new Res("pre", false);
        try (outer) { log.append("java9 twr;"); }
        p("twr existing var", log);
        log.setLength(0);

        try { throw new MyEx("wrapped", new MyEx("deep", 1)); }
        catch (MyEx e) { p("deep cause", e.getCause().getMessage() + " " + ((MyEx) e.getCause()).code); }
        try { throwNull(); } catch (NullPointerException e) { p("throw null", e.getMessage()); }
        p("catch order", catchOrder(0) + " " + catchOrder(1) + " " + catchOrder(2) + " " + catchOrder(3));
        try {
            recurse();
        } catch (StackOverflowError e) {
            p("StackOverflowError caught", (depth > 1000) + " " + e.getClass().getName());
        }
        depth = 0;
        try { recurse(); } catch (StackOverflowError e) { p("StackOverflowError again", depth > 1000); }
        p("deep but fine", depthWithLocals(5000));
        p("exception in finally replaces", finallyThrows());
        p("loop with try", loopTry());
        p("getStackTrace not null", new Exception().getStackTrace() != null);
        StringWriter sw = new StringWriter();
        new IOException("printed", new IllegalStateException("because")).printStackTrace(new PrintWriter(sw));
        String[] lines = sw.toString().split("\n");
        p("printStackTrace first line", lines[0]);
        boolean causedBy = false;
        for (String l : lines) if (l.startsWith("Caused by: java.lang.IllegalStateException: because")) causedBy = true;
        p("printStackTrace caused by", causedBy);
        Exception withSup = new Exception("top");
        withSup.addSuppressed(new IOException("sup1"));
        sw = new StringWriter();
        withSup.printStackTrace(new PrintWriter(sw));
        boolean hasSup = false;
        for (String l : sw.toString().split("\n")) if (l.startsWith("\tSuppressed: java.io.IOException: sup1")) hasSup = true;
        p("printStackTrace suppressed", hasSup);
        Exception custom = new Exception("st");
        custom.setStackTrace(new StackTraceElement[]{new StackTraceElement("Cls", "meth", "Cls.java", 12), new StackTraceElement("Cls2", "m2", null, -2)});
        sw = new StringWriter();
        custom.printStackTrace(new PrintWriter(sw));
        p("setStackTrace", sw.toString().replace("\n", "|"));
        p("StackTraceElement", new StackTraceElement("a.B", "c", "B.java", 3) + " " + new StackTraceElement("a.B", "c", null, -1) + " " + new StackTraceElement("a.B", "c", "B.java", -2));
    }
    static Res failOpen() { throw new IllegalStateException("open failed"); }
    static void throwNull() { RuntimeException e = null; throw e; }
    static String catchOrder(int k) {
        try {
            switch (k) {
                case 0: throw new FileNotFoundException();
                case 1: throw new IOException();
                case 2: throw new IllegalArgumentException();
                default: throw new NumberFormatException();
            }
        } catch (FileNotFoundException e) { return "FNF";
        } catch (IOException e) { return "IOE";
        } catch (NumberFormatException e) { return "NFE";
        } catch (RuntimeException e) { return "RTE";
        } catch (Exception e) { return "E"; }
    }
    @SuppressWarnings("finally")
    static String finallyThrows() {
        try {
            try { throw new IllegalStateException("first"); }
            finally { throw new IllegalArgumentException("second"); }
        } catch (RuntimeException e) { return e.getMessage() + " suppressed=" + e.getSuppressed().length; }
    }
    static int loopTry() {
        int sum = 0;
        for (int i = 0; i < 100; i++) {
            try {
                if (i % 7 == 0) throw new RuntimeException();
                sum += i;
            } catch (RuntimeException e) {
                sum -= 1;
            } finally {
                sum += 1000;
            }
        }
        return sum;
    }
}

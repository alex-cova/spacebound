// Stack trace contents for plain user frames (no lambdas or reflection, which the
// docs say are omitted natively): class, method, file and line for throws in static and
// instance methods, constructors, static initializers, nested classes, recursion and
// rethrow; Thread.getStackTrace; StackWalker; printStackTrace to System.out with causes,
// suppressed exceptions and "... n more".
import java.util.*;

public class StackTraces {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static String frames(Throwable t) {
        StringBuilder sb = new StringBuilder();
        for (StackTraceElement e : t.getStackTrace()) {
            sb.append("\n    ").append(e.getClassName()).append('.').append(e.getMethodName())
              .append('(').append(e.getFileName()).append(':').append(e.getLineNumber()).append(')')
              .append(e.isNativeMethod() ? " native" : "");
        }
        return sb.toString();
    }
    static void a() { b(); }
    static void b() { c(1); }
    static void c(int x) {
        if (x > 0)
            throw new IllegalStateException("from c");
    }
    static int divide(int x, int y) {
        return x
                / y;
    }
    static class Widget {
        Widget(int v) {
            if (v < 0) throw new IllegalArgumentException("negative " + v);
        }
        void method() { helper(); }
        private void helper() { Object o = null; o.toString(); }
    }
    static class Holder { static int v = init(); static int init() { throw new RuntimeException("clinit"); } }
    static int fact(int n) { if (n == 0) throw new ArithmeticException("bottom"); return n * fact(n - 1); }
    static void wrap() {
        try { a(); } catch (IllegalStateException e) { throw new RuntimeException("wrapped", e); }
    }
    static void rethrowSame() throws Exception {
        try { a(); } catch (IllegalStateException e) { throw e; }
    }

    public static void main(String[] args) {
        try { a(); } catch (Exception e) { p("static chain", e + frames(e)); }
        try { divide(1, 0); } catch (Exception e) { p("multi-line expr", e + frames(e)); }
        try { new Widget(-1); } catch (Exception e) { p("constructor", e + frames(e)); }
        try { new Widget(1).method(); } catch (Exception e) { p("instance + private", e.getClass().getName() + frames(e)); }
        try { System.out.println(Holder.v); } catch (Throwable e) { p("clinit", e + frames(e) + "\n  cause: " + e.getCause() + frames(e.getCause())); }
        try { fact(3); } catch (Exception e) { p("recursion", e + frames(e)); }
        try { wrap(); } catch (Exception e) { p("wrapped", e + frames(e) + "\n  cause " + e.getCause() + frames(e.getCause())); }
        try { rethrowSame(); } catch (Exception e) { p("rethrow keeps trace", e + frames(e)); }
        Exception created = makeException();
        p("created not thrown", created + frames(created));
        StackTraceElement[] here = Thread.currentThread().getStackTrace();
        StringBuilder sb = new StringBuilder();
        for (StackTraceElement e : here) sb.append(e.getClassName()).append('.').append(e.getMethodName()).append(' ');
        p("Thread.getStackTrace", sb.toString().trim());
        p("StackWalker", walker());
        p("StackWalker caller", Inner.callerName());
        Exception top = new Exception("top", new RuntimeException("mid", new Error("root")));
        top.addSuppressed(new IllegalStateException("sup"));
        System.out.println("printStackTrace:");
        top.printStackTrace(System.out);
        System.out.println("printStackTrace wrapped:");
        try { wrap(); } catch (Exception e) { e.printStackTrace(System.out); }
    }
    static Exception makeException() { return new Exception("made here"); }
    static String walker() {
        return StackWalker.getInstance().walk(s -> s.map(f -> f.getClassName() + "." + f.getMethodName() + ":" + f.getLineNumber()).toList()).toString();
    }
    static class Inner {
        static String callerName() {
            return StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE).getCallerClass().getName();
        }
    }
}

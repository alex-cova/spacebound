import java.io.PrintWriter;
import java.io.StringWriter;

/** Exceptions: messages, causes, traces, and the text the JVM adds. */
public class Thrown {
    static class Plain extends Exception { Plain(String m, Throwable c) { super(m, c); } }
    static class Quiet extends RuntimeException { Quiet() { super("quiet", null, false, false); } }
    static class Own extends RuntimeException { @Override public String getMessage() { return "own message"; } @Override public String toString() { return "Own!"; } }
    static class Localized extends RuntimeException { Localized() { super("raw"); } @Override public String getLocalizedMessage() { return "local"; } }
    static class NoTrace extends RuntimeException { @Override public synchronized Throwable fillInStackTrace() { return this; } }
    String text; Thrown next; int[] numbers; int[][] grid; static Thrown shared;
    Thrown find(int i, String s) { return null; }
    static Object none() { return null; }

    static void attempt(Runnable r) {
        try { r.run(); System.out.println("fine"); } catch (Throwable t) { System.out.println(t); }
    }
    static String trace(Throwable t) { StringWriter w = new StringWriter(); t.printStackTrace(new PrintWriter(w, true)); return w.toString(); }

    static void low(int n) throws Plain { if (n == 0) { try { throw new NumberFormatException("x1"); } catch (NumberFormatException e) { throw new Plain("low", e); } } low(n - 1); }
    static void high() { try { low(2); } catch (Plain e) { RuntimeException r = new RuntimeException(e); r.addSuppressed(new IllegalStateException("left", new Error("deep"))); throw r; } }

    static int depth; static void forever() { depth++; forever(); }

    public static void main(String[] args) {
        Thrown t = new Thrown(); Thrown[] many = new Thrown[2]; int i = 1; long l = 3; String s = null; Object o = "text"; Thrown empty = null; int[] ints = null; Object[][] grid = new Object[2][];
        attempt(() -> t.next.text = "x"); attempt(() -> t.text.length()); attempt(() -> t.next.next.text.trim()); attempt(() -> shared.numbers[0]++); attempt(() -> t.numbers[2] = 1);
        attempt(() -> System.out.println(t.grid[1][2])); attempt(() -> t.find(1, "a").find(2, null)); attempt(() -> none().toString()); attempt(() -> many[1].text.isEmpty()); attempt(() -> { throw null; });
        attempt(() -> { int n = (Integer) none(); }); attempt(() -> { synchronized (none()) { } }); attempt(() -> System.out.println(t.numbers.length)); attempt(() -> { for (Object x : (Object[]) none()) { } }); attempt(() -> { switch ((String) none()) { default: } });
        try { many[i].numbers[i + 1] = 2; } catch (NullPointerException e) { System.out.println(e.getMessage()); }
        try { grid[i][0].hashCode(); } catch (NullPointerException e) { System.out.println(e.getMessage()); }
        try { ints[(int) l]++; } catch (NullPointerException e) { System.out.println(e.getMessage()); }
        try { empty.find(i, s).text = s; } catch (NullPointerException e) { System.out.println(e.getMessage()); }
        try { s.concat("a").length(); } catch (NullPointerException e) { System.out.println(e.getMessage()); }
        try { t.next = (Thrown) o; } catch (ClassCastException e) { System.out.println(e.getMessage()); }
        attempt(() -> { Object x = 1; String y = (String) x; }); attempt(() -> { Object x = new int[0]; Thrown y = (Thrown) x; }); attempt(() -> { Object x = new Thrown[0]; String[] y = (String[]) x; });
        attempt(() -> Integer.parseInt("")); attempt(() -> Integer.parseInt(null)); attempt(() -> Long.parseLong("99999999999999999999")); attempt(() -> "abc".substring(2, 1)); attempt(() -> "abc".charAt(5)); attempt(() -> new StringBuilder("a").insert(3, "b")); attempt(() -> java.util.List.of(1).get(3)); attempt(() -> new java.util.ArrayList<>().get(0)); attempt(() -> java.util.List.of().iterator().next()); attempt(() -> java.util.List.of(1).add(2)); attempt(() -> new java.util.ArrayList<>(-1)); attempt(() -> java.util.Objects.requireNonNull(null, "must be"));

        System.out.println(new Own() + " " + new Own().getMessage() + " " + new Localized() + " " + new Quiet() + " " + new Quiet().getStackTrace().length + " " + new NoTrace().getStackTrace().length);
        System.out.println(new RuntimeException(new Error("inner")).getMessage() + " " + new RuntimeException((Throwable) null).getMessage() + " " + new Exception("m", new Error()).getCause() + " " + new Error().getCause());
        Exception e1 = new Exception("one"); Exception e2 = new Exception("two", e1); e1.initCause(e2); System.out.print(trace(e2));
        attempt(() -> { Exception x = new Exception("x"); x.initCause(x); }); attempt(() -> new Exception("x", null).initCause(new Error())); attempt(() -> { Exception x = new Exception("self"); x.addSuppressed(x); }); attempt(() -> new Exception().addSuppressed(null));
        try { high(); } catch (RuntimeException e) { System.out.print(trace(e)); StackTraceElement top = e.getStackTrace()[0]; System.out.println(top + " " + top.getClassName() + " " + top.getMethodName() + " " + top.getFileName() + " " + top.getLineNumber() + " " + top.isNativeMethod()); }
        Exception copied = new Exception("copied"); copied.setStackTrace(new StackTraceElement[] {new StackTraceElement("a.B", "c", "D.java", 5), new StackTraceElement("a.B", "c", null, -1), new StackTraceElement("a.B", "n", "D.java", -2)}); System.out.print(trace(copied));
        try { forever(); } catch (StackOverflowError e) { System.out.println(e + " " + (depth > 500) + " " + (e.getStackTrace().length > 100)); }
        try { forever(); } catch (StackOverflowError e) { System.out.println("again"); }
        Thread bad = new Thread(() -> { throw new Own(); }, "worker"); bad.setUncaughtExceptionHandler((thread, error) -> System.out.println(thread.getName() + " " + error)); bad.start(); try { bad.join(); } catch (InterruptedException e) { }
        new Object() { void inner() { throw new IllegalArgumentException("last", new Plain("cause", null)); } }.inner();
    }
}

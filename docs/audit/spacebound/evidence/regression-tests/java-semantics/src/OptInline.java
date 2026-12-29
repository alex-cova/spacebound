// Cross-class inlining candidates (--java-ir -O2 inlines small static/private/final
// methods of other classes): the class of an inlined static method must still be
// initialized at the call, an inlined getter on a null receiver must still throw a
// helpful NPE naming the method, an inlined method must see the callee's field values
// after the callee class initializer ran, and inlined pure arithmetic must keep Java
// wrapping semantics.
public class OptInline {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static Small nullSmall() { return null; }

    public static void main(String[] args) {
        System.out.println("before first call");
        int r = Tiny.twice(21);
        p("Tiny.twice", r);
        p("Tiny.addWrap", Tiny.addWrap(Integer.MAX_VALUE, 1) + " " + Tiny.mulWrap(65536, 65536) + " " + Tiny.shift(1, 33) + " " + Tiny.ushr(-1, 60L));
        System.out.println("before Lazy.k");
        p("Lazy.k", Lazy.k());
        Small s = new Small(5);
        p("getter", s.get() + " " + s.isPositive() + " " + s.plus(3));
        try { Small n = nullSmall(); p("null getter", n.get()); } catch (NullPointerException e) { p("null getter", e.getMessage()); }
        try { Small n = nullSmall(); p("null final method", n.plus(1)); } catch (NullPointerException e) { p("null final method", e.getMessage()); }
        try { p("null field read", nullSmall().v); } catch (NullPointerException e) { p("null field read", e.getMessage()); }
        long sum = 0;
        for (int i = 0; i < 1000; i++) sum += Tiny.twice(i) + new Small(i).get();
        p("loop of inlined calls", sum);
        p("Tiny constant from clinit", Tiny.base());
        p("double helper", Tiny.half(1) + " " + Tiny.half(-0.0) + " " + Tiny.isNaN(0.0 / 0.0));
        p("char helper", Tiny.next('z') + " " + (int) Tiny.next('\uffff'));
    }
}
class Tiny {
    static int BASE;
    static { System.out.println("Tiny.<clinit>"); BASE = 1000; }
    static int twice(int x) { return x * 2; }
    static int addWrap(int a, int b) { return a + b; }
    static int mulWrap(int a, int b) { return a * b; }
    static int shift(int a, int n) { return a << n; }
    static long ushr(long a, long n) { return a >>> n; }
    static int base() { return BASE; }
    static double half(double d) { return d / 2; }
    static boolean isNaN(double d) { return d != d; }
    static char next(char c) { return (char) (c + 1); }
}
class Lazy {
    static int K;
    static { System.out.println("Lazy.<clinit>"); K = 77; }
    static int k() { return 5; }
}
class Small {
    final int v;
    Small(int v) { this.v = v; }
    int get() { return v; }
    boolean isPositive() { return v > 0; }
    final int plus(int d) { return v + d; }
}

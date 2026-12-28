/** Methods whose summaries the gate checks. */
public final class Summaries {
    static Object kept;
    Object field;

    static int pure(int a) { return a * 3; }
    static Object same(Object a) { return a; }
    static Object through(Object a) { return same(a); }
    static void keep(Object a) { kept = a; }
    static void keepThrough(Object a) { keep(a); }
    static int read(Summaries s) { return s.field == null ? 0 : 1; }
    void store(Object a) { field = a; }
    static int even(int n) { return n == 0 ? 1 : odd(n - 1); }
    static int odd(int n) { return n == 0 ? 0 : even(n - 1); }
    static void unknown(Object a) { System.out.println(a); }
    static synchronized void locked() {}
    void lock() { synchronized (this) {} }

    public static void main(String[] args) {
        Summaries s = new Summaries();
        s.store(through("a"));
        keepThrough(s);
        System.out.println(pure(2) + " " + read(s) + " " + even(10));
        unknown("done");
        locked();
        s.lock();
    }
}

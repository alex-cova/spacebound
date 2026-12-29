import java.util.function.Supplier;

public class Checks {
    static int depth;
    static void recurse() { depth++; recurse(); }

    static void attempt(String name, Runnable r) {
        try {
            r.run();
            System.out.println(name + ": no exception");
        } catch (Throwable t) {
            System.out.println(name + ": " + t.getClass().getName() + ": " + t.getMessage());
        }
    }

    public static void main(String[] args) {
        int n = args.length;          // 0 at run time, unknown to the compiler
        attempt("aioobe-store", () -> { int[] a = new int[2]; a[5 + n] = 1; });
        attempt("aioobe-load", () -> { int[] a = new int[2]; System.out.println(a[-1 - n]); });
        attempt("npe-field", () -> { int[] a = (n == 0) ? null : new int[1]; System.out.println(a.length); });
        attempt("npe-call", () -> { String s = (n == 0) ? null : "x"; System.out.println(s.length()); });
        attempt("cce", () -> { Object o = (n == 0) ? (Object) Integer.valueOf(1) : "s"; String s = (String) o; System.out.println(s); });
        attempt("ase", () -> { Object[] o = new String[1]; o[0] = Integer.valueOf(n); });
        attempt("nase", () -> { int[] a = new int[-1 - n]; System.out.println(a.length); });
        attempt("div0", () -> { System.out.println(10 / n); });
        attempt("ldiv0", () -> { System.out.println(10L % (long) n); });
        attempt("substring", () -> { System.out.println("abc".substring(2 + n, 1)); });
        attempt("arraycopy", () -> { int[] a = new int[2]; System.arraycopy(a, 0, a, 1 + n, 5); });
        attempt("stackoverflow", () -> { recurse(); });
        System.out.println("depth>0: " + (depth > 0));
        System.out.println("done");
    }
}

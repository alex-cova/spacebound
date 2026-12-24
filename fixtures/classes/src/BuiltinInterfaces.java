import java.io.File;
import java.io.Serializable;
import java.lang.reflect.Type;
import java.util.function.Supplier;

// Calls through an interface that a built-in class implements.
public class BuiltinInterfaces {
    interface Named { String toString(); }
    record User(String name) implements Comparable<User>, Named {
        public int compareTo(User o) { return name.compareTo(o.name); }
    }
    enum Level { LOW, HIGH }

    static <T extends Comparable<T>> String show(T a, T b) {
        return a.toString() + " " + (a.hashCode() == b.hashCode()) + " " + a.equals(b) + " " + a.equals(null)
            + " " + a.equals("x");
    }
    static <T extends Comparable<T>> T max(T a, T b) { return a.compareTo(b) >= 0 ? a : b; }
    static <T extends Comparable<T>> int cmp(T a, T b) { return a.compareTo(b); }
    interface Compare { int apply(Comparable<Object> a, Object b); }
    interface Hash { int of(CharSequence s); }

    static String same(CharSequence a, Object b) { return a.equals(b) + " " + (a.hashCode() == b.hashCode()) + " " + a; }
    static String ser(Serializable s) { return s.toString() + " " + s.equals(s); }

    @SuppressWarnings("unchecked")
    static Comparable<Object> raw(Object o) { return (Comparable<Object>) o; }

    static void compare() {
        System.out.println(max(3, 4) + max("a", "b") + max(3L, 2L) + max(1.5, 2.5) + max('a', 'b') + max(true, false));
        System.out.println(max((byte) 1, (byte) 2) + " " + max((short) 1, (short) 2) + " " + max(1f, 2f));
        System.out.println(max(new File("a"), new File("b")) + " " + max(new User("ann"), new User("bob")));
        System.out.println(cmp(1.0, Double.NaN) + " " + cmp(0.0, -0.0) + " " + cmp("a", "abcd") + " " + cmp('a', 'e')
            + " " + cmp((byte) 1, (byte) 9) + " " + cmp((short) 20, (short) 3) + " " + cmp(5, 9) + " "
            + cmp(Level.LOW, Level.HIGH));
        try {
            System.out.println(raw("x").compareTo(5));
        } catch (ClassCastException e) {
            System.out.println(e.getMessage());
        }
        try {
            System.out.println(raw(5).compareTo("x"));
        } catch (ClassCastException e) {
            System.out.println(e.getMessage());
        }
        try {
            System.out.println(cmp(5, null));
        } catch (NullPointerException e) {
            System.out.println(e.getMessage());
        }
        Compare direct = Comparable::compareTo;
        System.out.println(direct.apply(raw("a"), "c"));
        Comparable<String> x = "x";
        Supplier<String> text = x::toString;
        Hash hash = CharSequence::hashCode;
        System.out.println(text.get() + hash.of("x"));
    }

    static void run() throws InterruptedException {
        Runnable r = new Thread(() -> System.out.println("ran in place"));
        r.run();
        r = new Thread((Runnable) null);
        r.run();
        Thread nested = new Thread(new Thread(() -> System.out.println("ran nested")));
        nested.start();
        nested.join();
    }

    public static void main(String[] args) throws InterruptedException {
        compare();
        run();
        Comparable<String> c = "x";
        System.out.println(c.toString() + c.hashCode() + c.equals("x") + c.equals("y"));
        System.out.println(show("x", "x"));
        System.out.println(show("x", "y"));
        System.out.println(show(5, 5));
        System.out.println(show(5L, 6L));
        System.out.println(show(1.5, 1.5));
        System.out.println(show('c', 'c'));
        System.out.println(show(true, false));
        System.out.println(show(new User("ann"), new User("ann")));
        System.out.println(show(Level.LOW, Level.HIGH));
        System.out.println(same("abc", "abc"));
        StringBuilder sb = new StringBuilder("built");
        System.out.println(same(sb, sb) + " " + sb.equals("built"));
        System.out.println(ser("s") + " " + ser(7) + " " + ser(Level.HIGH) + " " + ser(String.class));
        Serializable array = new int[0];
        System.out.println(array.equals(array) + " " + array.toString().startsWith("[I@"));
        Type t = String.class;
        System.out.println(t.toString() + " " + t.equals(String.class) + " " + (t.hashCode() == String.class.hashCode()));
        System.out.println(t.getTypeName());
        t = int[].class;
        System.out.println(t.getTypeName());
        CharSequence seq = "";
        System.out.println(seq.isEmpty() + " " + ((CharSequence) sb).isEmpty());
        Named n = new User("bob");
        System.out.println(n.toString() + n.equals(new User("bob")));
        Comparable<String> none = args.length > 5 ? "x" : null;
        try {
            System.out.println(none.hashCode());
        } catch (NullPointerException e) {
            System.out.println("npe");
        }
    }
}

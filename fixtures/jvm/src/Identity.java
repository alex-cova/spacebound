import java.util.HashMap;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.Map;
import java.util.Set;

/** What every object has: a class, an identity, equals, hashCode, toString and clone. */
public class Identity {
    static class Plain { }
    static class Point implements Cloneable {
        int x; int[] data = {1, 2}; Point next;
        Point(int x) { this.x = x; }
        @Override public boolean equals(Object o) { return o instanceof Point p && p.x == x; }
        @Override public int hashCode() { return x * 31; }
        @Override public Point clone() throws CloneNotSupportedException { return (Point) super.clone(); }
    }
    static class Point3 extends Point { long z = 1L << 40; double w = 2.5; Point3() { super(3); } @Override public String toString() { return "Point3[" + x + "," + z + "," + w + "]"; } }
    static class Stuck { Object copy() throws CloneNotSupportedException { return super.clone(); } }
    record Pair(Object a, int b) { }
    enum Color { RED, BLUE }

    static String shape(String s) { return s.replaceAll("@[0-9a-f]+$", "@hash"); }

    static void attempt(String what, Runnable action) {
        try { action.run(); System.out.println(what + " fine"); } catch (RuntimeException | Error e) { System.out.println(what + " " + e); }
    }

    public static void main(String[] args) throws Exception {
        Plain p = new Plain(), q = new Plain();
        System.out.println(shape(p.toString()) + " " + p.equals(p) + p.equals(q) + p.equals(null) + (p.hashCode() == p.hashCode()) + (p.hashCode() == System.identityHashCode(p)));
        System.out.println(p.toString().equals(p.getClass().getName() + "@" + Integer.toHexString(p.hashCode())) + " " + System.identityHashCode(null));
        Set<Integer> hashes = new HashSet<>();
        Object[] keep = new Object[2000];
        for (int i = 0; i < 2000; i++) { keep[i] = new Object(); hashes.add(keep[i].hashCode()); }
        System.out.println(hashes.size() > 1990);
        int before = p.hashCode(); System.gc(); System.out.println(before == p.hashCode());

        Point a = new Point(1); a.next = a; Point b = a.clone();
        b.data[0] = 9; b.x = 2;
        System.out.println(a.x + " " + a.data[0] + " " + (b.data == a.data) + (b.next == a) + (a.getClass() == b.getClass()) + a.equals(b));
        Point c = new Point3().clone();
        System.out.println(c + " " + (c instanceof Point3) + " " + shape(a.toString()) + " " + a.toString().endsWith("@1f"));
        try { new Stuck().copy(); } catch (CloneNotSupportedException e) { System.out.println(e); }

        Map<Object, String> map = new HashMap<>(); map.put(new Point(5), "five"); map.put(null, "none"); map.put(new Pair("k", 1), "pair"); map.put(Color.RED, "red");
        System.out.println(map.get(new Point(5)) + map.get(null) + map.get(new Pair("k", 1)) + map.get(Color.RED) + map.get(new Pair("k", 2)));
        IdentityHashMap<Object, String> same = new IdentityHashMap<>(); String s1 = new String("x"), s2 = new String("x"); same.put(s1, "1"); same.put(s2, "2");
        System.out.println(same.size() + same.get(s1) + same.get("x"));

        Object[] all = {p, a, "s", 1, 2L, 'c', 1.5f, true, new int[0], new String[0][], Color.BLUE, new Pair(null, 0), new Exception("m"), (Runnable) () -> { }, Plain.class, int.class, new Object() { }};
        for (Object o : all) {
            Class<?> k = o.getClass();
            System.out.println((k.getName().contains("ambda") ? "a lambda" : k.getName()) + " " + (k.getSuperclass() == null ? "-" : k.getSuperclass().getName()) + " " + k.isArray() + k.isInterface() + k.isEnum() + k.isRecord() + k.isPrimitive() + k.isAnonymousClass()
                + " " + (o instanceof Comparable) + (o instanceof Number) + (o instanceof CharSequence) + (o instanceof Cloneable) + (o instanceof java.io.Serializable) + " " + o.equals(o) + " " + (o.hashCode() == o.hashCode()));
        }
        System.out.println(int.class.getSuperclass() + " " + Runnable.class.getSuperclass() + " " + Object.class.getSuperclass() + " " + int[][].class.getSuperclass() + " " + Runnable.class + " " + int.class + " " + int[].class);
        System.out.println(new Pair(1, 2) + " " + new Pair(1, 2).equals(new Pair(1, 2)) + " " + new Pair("a", 2).hashCode() + " " + new Pair(null, -1).hashCode() + " " + Color.RED + Color.valueOf("BLUE").compareTo(Color.RED));

        // Arrays of arrays that the runtime makes have one class too. With a new one for each, this took minutes.
        var method = Identity.class.getMethod("main", String[].class);
        long before = System.nanoTime(), sum = 0;
        for (int i = 0; i < 100_000; i++) sum += method.getParameterAnnotations().length;
        System.out.println(sum + " " + (method.getParameterAnnotations().getClass() == java.lang.annotation.Annotation[][].class)
            + " " + (System.nanoTime() - before < 10_000_000_000L));

        Object lock = new Object();
        attempt("notify", lock::notify); attempt("notifyAll", lock::notifyAll);
        attempt("wait", () -> { try { lock.wait(1); } catch (InterruptedException e) { System.out.println(e); } });
        synchronized (lock) { long t = System.nanoTime(); lock.wait(20); System.out.println(System.nanoTime() - t > 15_000_000L); lock.notify(); }
        attempt("negative wait", () -> { synchronized (lock) { try { lock.wait(-1); } catch (InterruptedException e) { } } });
        attempt("valueOf", () -> Color.valueOf("GREEN")); attempt("valueOf null", () -> Color.valueOf(null));
    }
}

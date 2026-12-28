/** Folding, and checks that are removed, against the JVM. */
public final class Cleanup {
    static final class Node { Node next; int value; Node(int v, Node n) { value = v; next = n; } }

    static final class A {
        static int count;
        static { System.out.println("init A"); }
        static void hit() { count++; }
    }
    static final class B {
        static int count = 5;
        static { System.out.println("init B"); }
    }
    static final class Bad {
        static int count;
        static { if (count == 0) throw new RuntimeException("bad"); }
    }

    static int constants() {
        int a = 6 * 7;
        final boolean debug = false;
        if (debug) a++;
        long b = (1L << 63) - 1 + a;
        int c = (Integer.MIN_VALUE - 1) >>> 33;
        switch (a) { case 42: c += (int) b; break; default: c = 0; }
        return c + (byte) 200 + (short) 70000 + (char) -1;
    }

    static int twice(Node n) { return n.value + n.next.value + n.next.value + n.value; }

    static int guarded(Node n, boolean first) {
        int r = 0;
        if (first) r = n.value;
        return r + n.value;
    }

    static int branches(Node n) {
        if (n != null) return n.value;
        return n.value;
    }

    static int walk(Node n) {
        int sum = n.value;
        for (int i = 0; i < 5; i++) { sum += n.value; n = n.next; }
        return sum;
    }

    static String caught(Node n) {
        try {
            n.value = 1;
        } catch (NullPointerException e) {
            try { return "first, then " + n.value; }
            catch (NullPointerException again) { return "null twice"; }
        }
        return "set " + n.value;
    }

    static int classes(boolean a) {
        if (a) A.hit(); else B.count++;
        A.hit();
        B.count += A.count;
        return A.count + B.count;
    }

    static String failing() {
        String seen = "";
        for (int i = 0; i < 3; i++) {
            try { Bad.count++; seen += " ran"; }
            catch (Throwable t) { seen += " " + t.getClass().getSimpleName(); }
        }
        return seen;
    }

    static void npe(Runnable r) {
        try { r.run(); System.out.println("ran"); }
        catch (NullPointerException e) { System.out.println("NPE " + e.getStackTrace()[0].getLineNumber()); }
    }

    public static void main(String[] args) {
        System.out.println(constants());
        Node list = new Node(1, null);
        for (int i = 2; i < 10; i++) list = new Node(i, list);
        System.out.println(twice(list) + " " + guarded(list, true) + " " + guarded(list, false)
            + " " + branches(list) + " " + walk(list));
        npe(() -> twice(new Node(1, null)));
        npe(() -> guarded(null, true));
        npe(() -> guarded(null, false));
        npe(() -> branches(null));
        npe(() -> walk(new Node(1, new Node(2, null))));
        System.out.println(caught(null) + ", " + caught(list));
        System.out.println(classes(false) + " " + classes(true));
        System.out.println(failing());
    }
}

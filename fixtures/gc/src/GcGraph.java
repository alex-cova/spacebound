import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;

/** Reference shapes the collector must follow, checked after heavy churn. */
public class GcGraph {
    static class Node {
        Node next;
        int value;
        long wide;
        String label;
        Node(int value, Node next) {
            this.value = value;
            this.next = next;
            this.wide = value * 1000003L;
            this.label = "n" + value;
        }
    }

    static class Base {
        Object hidden = "base" + System.identityHashCode(null);
        int pad = 7;
    }

    /** Hides a field of its superclass: both slots hold live references. */
    static class Derived extends Base {
        Object hidden = "derived" + pad;
        String inherited() {
            return (String) ((Base) this).hidden;
        }
    }

    enum Color {
        RED(new int[] {1, 2, 3}), BLUE(new int[] {4, 5});
        final int[] parts;
        Color(int[] parts) {
            this.parts = parts;
        }
    }

    record Pair(String left, int count, Object right) {}

    interface Source {
        String get();
    }

    static Object staticField;
    static int[][] matrix;
    static Source captured;

    static void churn(int n) {
        Object keep = null;
        for (int i = 0; i < n; i++) {
            Object[] a = new Object[i % 40 + 1];
            a[0] = keep;
            keep = i % 16 == 0 ? null : a;
            String s = "churn" + i;
            if (s.length() == 0) {
                System.out.println(s);
            }
        }
    }

    static Source capture(String prefix, int number, Object tail) {
        return () -> prefix + number + tail;
    }

    static String deep(int depth) {
        String local = "d" + depth;
        if (depth == 0) {
            churn(3000);
            System.gc();
            return local;
        }
        String below = deep(depth - 1);
        return depth % 20 == 0 ? local + below : below;
    }

    public static void main(String[] args) {
        Node list = null;
        for (int i = 0; i < 2000; i++) {
            list = new Node(i, list);
        }
        Node ring = new Node(1, null);
        ring.next = new Node(2, new Node(3, ring));
        staticField = new Pair("left" + list.value, 5, new StringBuilder("sb").append(list.value));
        matrix = new int[30][40];
        matrix[29][39] = 99;
        captured = capture("cap" + list.value, 12, new Pair("in", 1, "side"));
        Derived derived = new Derived();
        Map<String, Integer> map = new HashMap<>();
        ArrayList<Object> values = new ArrayList<>();
        for (int i = 0; i < 1500; i++) {
            map.put("key" + i, i * 1000);
            values.add(i % 2 == 0 ? (Object) ("v" + i) : (Object) Integer.valueOf(i * 500));
        }
        int hash = System.identityHashCode(list);

        churn(30000);
        System.gc();
        churn(30000);

        long sum = 0;
        int count = 0;
        for (Node n = list; n != null; n = n.next) {
            if (!n.label.equals("n" + n.value) || n.wide != n.value * 1000003L) {
                System.out.println("corrupt node " + count);
                return;
            }
            sum += n.value;
            count++;
        }
        System.out.println("list " + count + " " + sum);
        System.out.println("ring " + (ring.next.next.next == ring) + " " + ring.next.next.label);
        Pair pair = (Pair) staticField;
        System.out.println("pair " + pair.left() + " " + pair.count() + " " + pair.right());
        System.out.println("matrix " + matrix.length + " " + matrix[29][39]);
        System.out.println("captured " + captured.get());
        System.out.println("hidden " + derived.inherited() + " " + derived.hidden);
        System.out.println("enum " + Color.RED.parts[2] + Color.BLUE.parts[1]);
        long mapped = 0;
        for (int i = 0; i < 1500; i++) {
            mapped += map.get("key" + i);
        }
        System.out.println("map " + map.size() + " " + mapped + " " + values.get(10) + " " + values.get(11));
        System.out.println("identity " + (hash == System.identityHashCode(list)));
        System.out.println("interned " + ("lit" == "lit".intern()) + " " + ("a" + count).intern().equals("a2000"));
        System.out.println("deep " + deep(60));
    }
}

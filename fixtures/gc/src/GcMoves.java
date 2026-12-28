import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedList;
import java.util.List;
import java.util.Map;
import java.util.function.Supplier;

/** Survivors of a crowd: enough memory becomes free for the collector to move them, also without stress mode. */
public class GcMoves {
    interface Shape { double area(); }

    record Square(double side) implements Shape { public double area() { return side * side; } }

    record Pair(Shape first, Shape second, String name) implements Shape {
        public double area() { return first.area() + second.area(); }
    }

    static final class Node {
        Node next;
        final int[] numbers;
        final Object[] objects;
        final Supplier<String> later;
        final StringBuilder text = new StringBuilder();

        Node(int i, Node next) {
            this.next = next;
            numbers = new int[] {i, i + 1};
            objects = new Object[] {this, numbers, "text " + i, new Square(i)};
            later = () -> "later " + i + objects[2];
            text.append("built ").append(i);
        }

        boolean isWhole(int i) {
            return objects[0] == this && objects[1] == numbers && numbers[1] == i + 1 && objects[2].equals("text " + i)
                && later.get().equals("later " + i + "text " + i) && text.toString().equals("built " + i)
                && ((Shape) objects[3]).area() == (double) i * i;
        }
    }

    static Node list;
    static Map<String, Pair> map = new HashMap<>();
    static List<Object> linked = new LinkedList<>();
    static int[] hashes = new int[100];
    static Object[] hashed = new Object[100];

    static void crowd(int round) {
        Object[] all = new Object[200_000];
        Node kept = null;
        for (int i = 0; i < all.length; i++) {
            all[i] = i % 2 == 0 ? new Square(i) : new long[i % 9];
            if (i % 100 == 0) {
                kept = new Node(i, kept);
                map.put("key " + round + " " + i, new Pair(new Square(i), new Square(2), "pair " + i));
                linked.add("linked " + i);
            }
        }
        list = kept;
        for (int i = 0; i < hashed.length; i++) {
            hashed[i] = all[i * 1000];
            hashes[i] = System.identityHashCode(hashed[i]);
        }
    }

    static void check(int round) {
        int whole = 0;
        int i = 199_900;
        for (Node n = list; n != null; n = n.next, i -= 100) { if (n.isWhole(i)) { whole++; } }
        double area = 0;
        for (Map.Entry<String, Pair> e : map.entrySet()) {
            Pair pair = e.getValue();
            if (e.getKey().endsWith(" " + pair.name().substring(5))) { area += pair.area(); }
        }
        int same = 0;
        for (int k = 0; k < hashed.length; k++) { if (System.identityHashCode(hashed[k]) == hashes[k]) { same++; } }
        System.out.println(round + ": " + whole + " nodes, " + map.size() + " pairs of " + area + ", " + linked.size() + " "
            + linked.get(linked.size() - 1) + ", " + same + " hashes");
    }

    public static void main(String[] args) throws Exception {
        for (int round = 0; round < 4; round++) {
            crowd(round);
            check(round);
            System.gc();
            check(round);
            List<Thread> threads = new ArrayList<>();
            for (int t = 0; t < 3; t++) {
                Thread thread = new Thread(() -> {
                    long sum = 0;
                    for (int k = 0; k < 300_000; k++) { sum += new int[k % 30].length; }
                    synchronized (map) { linked.add("thread " + (sum > 0)); }
                });
                thread.start();
                threads.add(thread);
            }
            for (Thread thread : threads) { thread.join(); }
            System.gc();
            check(round);
        }
    }
}

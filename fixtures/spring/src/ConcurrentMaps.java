import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.StringJoiner;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentMap;
import java.util.concurrent.CopyOnWriteArraySet;

/** The concurrent and queue collections Spring's bean factory is built on. */
public class ConcurrentMaps {
    /** Every key in one bin, so the bin turns into a tree. */
    static final class Clash implements Comparable<Clash> {
        final int id;
        Clash(int id) { this.id = id; }
        @Override public int hashCode() { return 42; }
        @Override public boolean equals(Object o) { return o instanceof Clash c && c.id == id; }
        @Override public int compareTo(Clash o) { return Integer.compare(id, o.id); }
    }

    /** Same, without an order. */
    static final class Blob {
        final int id;
        Blob(int id) { this.id = id; }
        @Override public int hashCode() { return 7; }
        @Override public boolean equals(Object o) { return o instanceof Blob b && b.id == id; }
    }

    static void basics() {
        ConcurrentMap<String, Integer> map = new ConcurrentHashMap<>(16);
        System.out.println(map.put("a", 1) + " " + map.put("a", 2) + " " + map.putIfAbsent("a", 3)
            + " " + map.putIfAbsent("b", 4) + " " + map.get("a") + " " + map.get("zz"));
        System.out.println(map.computeIfAbsent("c", k -> k.length()) + " " + map.computeIfAbsent("c", k -> 99));
        System.out.println(map.computeIfPresent("c", (k, v) -> v + 10) + " " + map.computeIfPresent("q", (k, v) -> 1));
        System.out.println(map.compute("d", (k, v) -> v == null ? 5 : v) + " " + map.compute("d", (k, v) -> null)
            + " " + map.containsKey("d"));
        System.out.println(map.merge("a", 40, (x, y) -> x + y) + " " + map.merge("e", 6, (x, y) -> x + y));
        System.out.println(map.replace("e", 6, 7) + " " + map.replace("e", 6, 8) + " " + map.remove("e", 1)
            + " " + map.remove("e", 7) + " " + map.remove("e") + " " + map.size());
        System.out.println(map + " " + map.getOrDefault("none", -1) + " " + map.containsValue(42));
        System.out.println(map.equals(Map.of("a", 42, "b", 4, "c", 11)) + " " + (map.hashCode() == Map.of("a", 42, "b", 4, "c", 11).hashCode()));
        for (Map.Entry<String, Integer> entry : map.entrySet()) entry.setValue(entry.getValue() * 2);
        map.forEach((k, v) -> System.out.println(k + "=" + v));
        try {
            map.put(null, 1);
        } catch (NullPointerException e) {
            System.out.println("null key");
        }
        try {
            map.computeIfAbsent("x", k -> { throw new IllegalStateException("no " + k); });
        } catch (IllegalStateException e) {
            System.out.println(e.getMessage() + " " + map.containsKey("x"));
        }
        map.clear();
        System.out.println(map.isEmpty() + " " + map);
    }

    static void growth() {
        ConcurrentHashMap<Integer, String> map = new ConcurrentHashMap<>();
        for (int i = 0; i < 20000; i++) map.put(i * 7, "v" + i);
        long sum = 0;
        for (int key : map.keySet()) sum += key;
        System.out.println(map.size() + " " + map.mappingCount() + " " + sum + " " + map.get(7 * 19999));
        Iterator<Integer> it = map.keySet().iterator();
        while (it.hasNext()) if (it.next() % 2 == 0) it.remove();
        System.out.println(map.size() + " " + map.get(14) + " " + map.get(21));
        map.values().removeIf(v -> v.length() > 4);
        System.out.println(map.size());
    }

    static void trees() {
        ConcurrentHashMap<Clash, Integer> map = new ConcurrentHashMap<>(256);
        for (int i = 0; i < 200; i++) map.put(new Clash(i), i);
        int sum = 0;
        for (int i = 0; i < 200; i++) sum += map.get(new Clash(i));
        System.out.println(map.size() + " " + sum + " " + map.get(new Clash(200)));
        for (int i = 0; i < 197; i++) map.remove(new Clash(i));
        System.out.println(map.size() + " " + map.get(new Clash(198)) + " " + map.get(new Clash(3)));
        ConcurrentHashMap<Blob, Integer> blobs = new ConcurrentHashMap<>(256);
        for (int i = 0; i < 100; i++) blobs.put(new Blob(i), i);
        sum = 0;
        for (int i = 0; i < 100; i++) sum += blobs.get(new Blob(i));
        System.out.println(blobs.size() + " " + sum);
        // The same through HashMap, whose tree bins share the code shape.
        java.util.HashMap<Clash, Integer> plain = new java.util.HashMap<>(256);
        for (int i = 0; i < 100; i++) plain.put(new Clash((i * 37) % 100), i);
        StringBuilder order = new StringBuilder();
        for (Clash key : plain.keySet()) order.append(key.id).append(' ');
        System.out.println(plain.get(new Clash(37)) + " " + order);
    }

    static void threads() throws InterruptedException {
        ConcurrentHashMap<Integer, Integer> counts = new ConcurrentHashMap<>();
        Set<String> names = ConcurrentHashMap.newKeySet();
        Thread[] workers = new Thread[4];
        for (int t = 0; t < workers.length; t++) {
            int id = t;
            workers[t] = new Thread(() -> {
                for (int i = 0; i < 20000; i++) {
                    counts.merge(i % 1000, 1, (x, y) -> x + y);
                    if (i % 100 == 0) names.add("n" + (i + id));
                }
            });
            workers[t].start();
        }
        for (Thread worker : workers) worker.join();
        int total = 0;
        for (int v : counts.values()) total += v;
        System.out.println(counts.size() + " " + total + " " + names.size() + " " + names.contains("n103"));
    }

    static void others() {
        Deque<String> deque = new ArrayDeque<>();
        for (int i = 0; i < 40; i++) { deque.addLast("l" + i); deque.push("f" + i); }
        System.out.println(deque.size() + " " + deque.peek() + " " + deque.pollLast() + " " + deque.pop()
            + " " + deque.peekFirst() + " " + deque.contains("l3") + " " + deque.remove("l3") + " " + deque.contains("l3"));
        StringBuilder order = new StringBuilder();
        for (Iterator<String> it = deque.descendingIterator(); it.hasNext();) order.append(it.next()).append(' ');
        System.out.println(order);
        deque.removeIf(s -> s.startsWith("f"));
        System.out.println(deque);
        deque.clear();
        System.out.println(deque.poll() + " " + deque.isEmpty());
        try {
            deque.pop();
        } catch (java.util.NoSuchElementException e) {
            System.out.println("empty " + e.getMessage());
        }

        StringJoiner joiner = new StringJoiner(", ", "[", "]");
        joiner.setEmptyValue("nothing");
        System.out.println(joiner + " " + joiner.length());
        joiner.add("one").add("two").merge(new StringJoiner("-").add("3").add("4"));
        System.out.println(joiner + " " + joiner.length());

        Set<String> set = new CopyOnWriteArraySet<>(List.of("p", "q", "p"));
        for (String s : set) set.add(s + s);
        System.out.println(set + " " + set.contains("qq") + " " + set.add("p") + " " + set.remove("q") + " " + set.size());
        List<String> copy = new ArrayList<>(set);
        System.out.println(copy.equals(List.of("p", "pp", "qq")));

        char[] letters = {'s', 'p', 'r', 'i', 'n', 'g'};
        String whole = new String(letters), part = new String(letters, 1, 3);
        letters[0] = 'x';
        System.out.println(whole + " " + part + " " + (whole == "spring") + " " + new String(new char[0]).isEmpty());
        System.out.println("MiXeD \u00c9".toLowerCase(java.util.Locale.ROOT).equals("mixed \u00e9")
            + " " + "stra\u00dfe".toUpperCase(java.util.Locale.ENGLISH));
        try {
            new String(letters, 4, 9);
        } catch (StringIndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }
    }

    public static void main(String[] args) throws InterruptedException {
        basics();
        growth();
        trees();
        threads();
        others();
    }
}

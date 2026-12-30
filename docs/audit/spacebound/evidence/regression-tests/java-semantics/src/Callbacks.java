// Exceptions and side effects that pass through JDK code back into the program:
// comparators in sort and TreeMap, hashCode/equals in HashMap, toString in
// String.valueOf/format/join, Iterable.forEach, computeIfAbsent, streams,
// Objects.toString, and the order in which the program's methods run.
import java.util.*;
import java.util.function.*;
import java.util.stream.*;

public class Callbacks {
    static final StringBuilder log = new StringBuilder();
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static class Boom extends RuntimeException { Boom(String s) { super(s); } }

    static final class K {
        final int id; final int fail;
        K(int id, int fail) { this.id = id; this.fail = fail; }
        @Override public int hashCode() { log.append('h').append(id).append(' '); if (fail == 1) throw new Boom("hashCode " + id); return id % 2; }
        @Override public boolean equals(Object o) { log.append('e').append(id).append(' '); if (fail == 2) throw new Boom("equals " + id); return o instanceof K k && k.id == id; }
        @Override public String toString() { log.append('s').append(id).append(' '); if (fail == 3) throw new Boom("toString " + id); return "K" + id; }
    }

    static void t(String name, Runnable r) {
        log.setLength(0);
        try { r.run(); p(name, "ok [" + log.toString().trim() + "]"); }
        catch (Boom e) { p(name, "Boom " + e.getMessage() + " [" + log.toString().trim() + "]"); }
        catch (Throwable e) { p(name, e.getClass().getName() + " " + e.getMessage() + " [" + log.toString().trim() + "]"); }
    }

    public static void main(String[] args) {
        t("map put", () -> { Map<K, Integer> m = new HashMap<>(); m.put(new K(1, 0), 1); m.put(new K(3, 0), 2); m.put(new K(1, 0), 3); log.append(m.size()); });
        t("map hashCode throws", () -> new HashMap<K, Integer>().put(new K(2, 1), 1));
        t("map equals throws", () -> { Map<K, Integer> m = new HashMap<>(); m.put(new K(1, 0), 1); m.put(new K(3, 2), 2); });
        t("set contains", () -> { Set<K> s = new HashSet<>(List.of()); s.add(new K(4, 0)); log.append(s.contains(new K(4, 0))); });
        t("List.of hashCode", () -> List.of(new K(1, 0), new K(2, 0)).hashCode());
        t("indexOf", () -> log.append(new ArrayList<>(List.of(new K(1, 0), new K(2, 0))).indexOf(new K(2, 0))));
        t("valueOf", () -> log.append(String.valueOf(new K(5, 0))));
        t("valueOf throws", () -> String.valueOf(new K(5, 3)));
        t("format", () -> log.append(String.format("%s %s", new K(1, 0), new K(2, 0))));
        t("format throws", () -> String.format("%s %s", new K(1, 0), new K(2, 3)));
        t("concat order", () -> log.append("" + new K(1, 0) + new K(2, 0)));
        t("join list", () -> log.append(new ArrayList<>(List.of(new K(1, 0), new K(2, 0))).toString()));
        t("Objects", () -> log.append(Objects.toString(new K(9, 0))).append(Objects.hash(new K(8, 0))).append(Objects.equals(new K(7, 0), new K(7, 0))));
        t("sort comparator throws", () -> { List<Integer> l = new ArrayList<>(List.of(5, 3, 1)); l.sort((a, b) -> { log.append(a).append('<').append(b).append(' '); throw new Boom("compare"); }); });
        t("sort comparator", () -> { Integer[] a = {5, 3, 9, 1, 7}; Arrays.sort(a, (x, y) -> { log.append(x).append(':').append(y).append(' '); return y - x; }); log.append(Arrays.toString(a)); });
        t("treemap comparator", () -> { TreeMap<Integer, Integer> m = new TreeMap<>((a, b) -> { log.append(a).append('?').append(b).append(' '); return a - b; }); m.put(2, 0); m.put(1, 0); m.put(3, 0); });
        t("treemap natural CCE", () -> { TreeMap<Object, Integer> m = new TreeMap<>(); m.put(new Object(), 0); });
        t("forEach throws", () -> Stream.of(1, 2, 3).forEach(i -> { log.append(i); if (i == 2) throw new Boom("at 2"); }));
        t("stream laziness", () -> log.append(Stream.of(1, 2, 3, 4).peek(i -> log.append('p').append(i)).filter(i -> i % 2 == 0).map(i -> i * 10).findFirst().get()));
        t("stream sorted throws", () -> Stream.of("b", "a").sorted((a, b) -> { throw new Boom("sorted"); }).count());
        t("computeIfAbsent throws", () -> { Map<String, Integer> m = new HashMap<>(); try { m.computeIfAbsent("x", k -> { throw new Boom("compute"); }); } finally { log.append(m.containsKey("x")); } });
        t("merge remove", () -> { Map<String, Integer> m = new HashMap<>(Map.of("a", 1)); m.merge("a", 1, (x, y) -> null); log.append(m); });
        t("iterator for-each", () -> { Iterable<Integer> it = () -> new Iterator<>() { int i; public boolean hasNext() { log.append("hn "); return i < 2; } public Integer next() { log.append("n "); return i++; } }; for (int v : it) log.append(v).append(' '); });
        t("AutoCloseable order", () -> { try (AutoCloseable a = () -> log.append("close-a "); AutoCloseable b = () -> { log.append("close-b "); throw new Boom("close"); }) { log.append("body "); throw new Boom("body"); } catch (Boom e) { log.append("caught ").append(e.getMessage()).append(" suppressed ").append(e.getSuppressed().length); } catch (Exception e) { log.append(e); } });
        t("Thread run callbacks", () -> { Thread th = new Thread(() -> log.append("ran")); th.run(); log.append(" ").append(th.getState()); });
        t("Optional chain", () -> log.append(Optional.of(3).map(i -> i * 2).filter(i -> i > 5).map(String::valueOf).orElseGet(() -> "none")));
        t("Iterator remove", () -> { List<Integer> l = new ArrayList<>(List.of(1, 2, 3, 4)); l.removeIf(i -> { log.append(i); return i % 2 == 0; }); log.append(l); });
        t("CME", () -> { List<Integer> l = new ArrayList<>(List.of(1, 2, 3)); for (Integer i : l) l.add(i); });
        t("map forEach CME", () -> { Map<Integer, Integer> m = new HashMap<>(Map.of(1, 1, 2, 2)); m.forEach((k, v) -> m.put(k + 10, v)); });
        t("Arrays.setAll throws", () -> { int[] a = new int[3]; try { Arrays.setAll(a, i -> { if (i == 2) throw new Boom("setAll"); return i + 1; }); } finally { log.append(Arrays.toString(a)); } });
    }
}

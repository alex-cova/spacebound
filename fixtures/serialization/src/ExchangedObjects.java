import java.io.*;
import java.util.*;

/** Writes objects to a file or reads them from one, so that a JVM and a native program can exchange them. */
public class ExchangedObjects {
    record Point(int x, String label) implements Serializable {}

    static class Shop implements Serializable {
        String name;
        List<Point> points = new ArrayList<>();
        Map<String, Object> more = new TreeMap<>(Comparator.reverseOrder());
        Shop next;
    }

    static Object make() {
        var shop = new Shop();
        shop.name = "Łódź";
        shop.points.add(new Point(1, "a"));
        shop.points.add(null);
        shop.more.put("time", java.time.LocalDateTime.of(2026, 1, 2, 3, 4));
        shop.more.put("amount", new java.math.BigDecimal("12.50"));
        shop.more.put("locale", Locale.CANADA_FRENCH);
        shop.more.put("list", List.of(1, 2L, 'c'));
        shop.more.put("set", new HashSet<>(Set.of("one")));
        shop.more.put("fail", new IllegalStateException("bad", new IOException("cause")));
        shop.more.put("queue", new ArrayDeque<>(List.of(1, 2)));
        shop.more.put("bits", BitSet.valueOf(new long[] {5}));
        shop.more.put("url", java.net.URI.create("http://example.org/a?b"));
        shop.more.put("unmodifiable", Collections.unmodifiableMap(new LinkedHashMap<>(Map.of("k", 1))));
        shop.more.put("concurrent", new java.util.concurrent.ConcurrentHashMap<>(Map.of("z", 26)));
        shop.next = shop;
        return shop;
    }

    static String show(Object value) {
        return switch (value) {
            case null -> "null";
            case Shop shop -> shop.name + shop.points + (shop.next == shop) + shop.more.entrySet().stream().map(e -> e.getKey() + "=" + show(e.getValue())).toList();
            case Throwable t -> t + " " + t.getCause() + " " + t.getStackTrace().length + t.getStackTrace()[0].getMethodName();
            default -> value.getClass().getName() + ":" + value;
        };
    }

    public static void main(String[] args) throws Exception {
        if (args[0].equals("write")) {
            try (var out = new ObjectOutputStream(new FileOutputStream(args[1]))) {
                out.writeObject(make());
            }
        } else {
            try (var in = new ObjectInputStream(new FileInputStream(args[1]))) {
                System.out.println(show(in.readObject()));
            }
        }
    }
}

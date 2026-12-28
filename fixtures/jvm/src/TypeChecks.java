import java.util.ArrayList;
import java.util.List;
import java.util.function.IntFunction;
import java.util.function.Supplier;
import java.util.function.ToIntFunction;

/** Casts, instanceof and array stores that see one class, many classes, null, and classes that don't fit, in any order. */
public class TypeChecks {
    interface Shape { int sides(); }
    interface Named { default String called() { return getClass().getSimpleName(); } }
    static class Square implements Shape { public int sides() { return 4; } }
    static class Tile extends Square implements Named { }
    static final class Circle implements Shape, Named { public int sides() { return 0; } }
    static class Plain { }

    static String is(Object o) {
        return (o instanceof Shape ? "S" : "-") + (o instanceof Named ? "N" : "-") + (o instanceof Square ? "Q" : "-")
            + (o instanceof Circle ? "C" : "-") + (o instanceof Object[] ? "A" : "-") + (o instanceof int[] ? "I" : "-")
            + (o instanceof Shape[] ? "H" : "-") + (o instanceof Comparable ? "c" : "-") + (o instanceof Cloneable ? "l" : "-");
    }

    static String as(Object o) {
        StringBuilder text = new StringBuilder();
        List<Supplier<Object>> casts = List.of(() -> (Shape) o, () -> (Named) o, () -> (Square) o, () -> (Circle) o,
            () -> (Object[]) o, () -> (int[]) o, () -> (Shape[]) o, () -> (Comparable<?>) o);
        for (Supplier<Object> cast : casts) {
            try { text.append(cast.get() == o ? '+' : '?'); } catch (ClassCastException e) { text.append('-'); }
        }
        return text.toString();
    }

    static String message(Object o) {
        try { return "" + ((Tile) o).sides(); } catch (ClassCastException | NullPointerException e) { return e.getClass().getSimpleName() + " " + e.getMessage(); }
    }

    static String store(Object[] array, Object value) {
        try { array[0] = value; return array[0] == value ? "ok" : "lost"; } catch (ArrayStoreException e) { return e.toString(); }
    }

    static String text(Object o) { return o + "|" + o.hashCode() + "|" + o.equals("7") + "|" + o.equals(o); }

    @SuppressWarnings("unchecked")
    static <T> T unchecked(Object o) { return (T) o; }

    public static void main(String[] args) throws Exception {
        Object[] all = {new Square(), new Tile(), new Circle(), new Plain(), "text", 7, 7L, new Object[1], new int[1], new Tile[1],
            new String[1], new int[1][1], new ArrayList<>(), null};
        // Forwards and backwards, so that each class comes after another that passed or failed.
        for (int i = 0; i < 2 * all.length; i++) {
            Object o = all[i < all.length ? i : 2 * all.length - 1 - i];
            System.out.println((o == null ? "null" : o.getClass().getSimpleName()) + " " + is(o) + " " + as(o) + " " + message(o));
        }
        Object[][] arrays = {new Object[1], new Shape[1], new Square[1], new Tile[1], new String[1], new Number[1], new int[1][], new Object[1][]};
        for (Object[] array : arrays)
            for (Object value : all) if (value != null) System.out.println(array.getClass().getSimpleName() + " " + value.getClass().getSimpleName() + " " + store(array, value));
        for (Object o : new Object[] {"7", 7, 7L, 'c', 1.5, true, (byte) 3, new StringBuilder("7").toString(), List.of("7"), "", "naïve 😀"}) System.out.println(text(o));
        ToIntFunction<Integer> unbox = Integer::intValue;
        for (Object o : new Object[] {41, "no", 42L, null}) {
            try { System.out.println(unbox.applyAsInt(unchecked(o))); } catch (ClassCastException | NullPointerException e) { System.out.println(e.getClass().getSimpleName()); }
        }
        // One place that several threads show different classes at the same time.
        IntFunction<Object> make = k -> switch (k % 4) { case 0 -> new Square(); case 1 -> new Tile(); case 2 -> new Circle(); default -> new Plain(); };
        long[] sums = new long[4];
        Thread[] threads = new Thread[4];
        for (int t = 0; t < threads.length; t++) {
            int id = t;
            threads[t] = new Thread(() -> {
                Object[] mine = {make.apply(id), make.apply(id + 1), make.apply(id + 2), make.apply(id + 3)};
                for (int i = 0; i < 200_000; i++) {
                    Object o = mine[i & 3];
                    if (o instanceof Shape s) sums[id] += 1 + s.sides();
                    if (o instanceof Named) sums[id] += 100;
                    try { sums[id] += ((Shape) o).sides(); } catch (ClassCastException e) { sums[id] += 1000; }
                }
            });
            threads[t].start();
        }
        for (Thread thread : threads) thread.join();
        for (long sum : sums) System.out.println(sum);
    }
}

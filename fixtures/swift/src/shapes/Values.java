package shapes;

import java.lang.ref.WeakReference;
import java.util.*;

/** Everything that can go in and out. */
public final class Values {
    private Values() { }

    public static boolean[] flip(boolean[] in) { for (int i = 0; i < in.length; i++) in[i] = !in[i]; return in; }

    public static short[] shorts(short... in) { return in; }

    public static char[] chars(String text) { return text.toCharArray(); }

    public static int sum(int... in) { int sum = 0; for (int i : in) sum += i; return sum; }

    public static long[] longs(int count) { long[] out = new long[count]; Arrays.setAll(out, i -> 1L << i); return out; }

    public static float[] floats(float... in) { return in; }

    public static double[] doubles(double[] in) { return in; }

    public static byte[][] pieces(byte[]... in) { return in; }

    public static int[][] grid(int[][] in) {
        int[][] out = new int[in.length + 1][];
        for (int i = 0; i < in.length; i++) out[i] = in[i] == null ? new int[] {-1} : in[i].clone();
        return out;
    }

    public static String[] split(String text) { return text.split(","); }

    public static String join(String... parts) { return parts == null ? null : parts.length + Arrays.toString(parts); }

    public static Shape[] sorted(Shape... shapes) { Arrays.sort(shapes); return shapes; }

    public static Object[] objects() { return new Object[] {"text", 1, null, new Square(2), new int[] {1}, 'c'}; }

    public static String describe(Object... objects) {
        if (objects == null) return "none";
        StringBuilder out = new StringBuilder();
        for (Object object : objects) out.append(object == null ? "null" : object.getClass().getSimpleName() + " " + object).append("; ");
        return out.toString();
    }

    public static Object same(Object object) { return object; }

    public static Integer half(Integer number) { return number == null || number % 2 != 0 ? null : number / 2; }

    public static Boolean not(Boolean value) { return value == null ? null : !value; }

    public static Integer[] boxes(Integer... in) { return in; }

    public static int length(CharSequence text) { return text.length(); }

    public static List<String> words(String text) { return text.isEmpty() ? null : new ArrayList<>(Arrays.asList(text.split(" "))); }

    public static List<Shape> shapes(int count) { List<Shape> out = new ArrayList<>(); for (int i = 1; i <= count; i++) out.add(i % 2 == 0 ? new Circle(i) : new Square(i)); return out; }

    public static List<String> withNull() { return Arrays.asList("a", null); }

    public static Map<String, Integer> lengths(Collection<String> words) { Map<String, Integer> out = new TreeMap<>(); for (String word : words) out.put(word, word.length()); return out; }

    public static String show(Map<String, List<Integer>> map) { return new TreeMap<>(map).toString(); }

    public static String kind(Iterable<?> of) { return of.getClass().getSimpleName() + of; }

    public static Set<Shape.Style> styles() { return EnumSet.allOf(Shape.Style.class); }

    public static double total(Collection<? extends Shape> shapes) { double sum = 0; for (Shape shape : shapes) sum += shape.area(); return sum; }

    public static <T extends Comparable<T>> T larger(T a, T b) { return a.compareTo(b) > 0 ? a : b; }

    public static Named nobody() { return null; }

    // The objects that Swift lets go of.

    private static final List<WeakReference<Object>> seen = new ArrayList<>();

    public static synchronized Object watch(Object object) { seen.add(new WeakReference<>(object)); return object; }

    public static synchronized int alive() {
        System.gc();
        int count = 0;
        for (WeakReference<Object> one : seen) if (one.get() != null) count++;
        return count;
    }

    public static synchronized void forget() { seen.clear(); }

    /** An object with garbage made around it, so that it is in a chunk that empties. */
    public static Square among(int number) {
        Object[] garbage = new Object[50];
        for (int i = 0; i < garbage.length; i++) garbage[i] = new Square(i);
        Square kept = new Square(number);
        for (int i = 0; i < garbage.length; i++) garbage[i] = new Square(i);
        return kept;
    }

    /** Some of many objects, far apart in the heap. The rest is garbage, so a collection moves these together. */
    public static List<Square> apart(int count, int distance) {
        List<Square> kept = new ArrayList<>();
        Square[] all = new Square[count * distance];
        for (int i = 0; i < all.length; i++) all[i] = new Square(i);
        for (int i = 0; i < all.length; i += distance) kept.add(all[i]);
        return kept;
    }
}

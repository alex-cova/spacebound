import java.util.Arrays;

/** Arrays of every element type: creation, reading, writing, limits, the store check, and many dimensions. */
public class Arrays1 {
    interface Shape {}
    record Dot(int x) implements Shape {}
    record Box(Dot corner) implements Shape {}

    static void attempt(String what, Runnable action) {
        try {
            action.run();
            System.out.println(what + ": fine");
        } catch (Throwable t) {
            System.out.println(what + ": " + t);
        }
    }

    static Object hide(Object o) { return o; }

    public static void main(String[] args) {
        stores();
        limits();
        nulls();
        sizes();
        storeChecks();
        dimensions();
        types();
        copies();
        order();
        sorting();
    }

    /** Half a million values, which take minutes where the time is the square of the length. */
    static void sorting() {
        int n = 500000;
        long seed = 1;
        int[] ints = new int[n]; long[] longs = new long[n]; short[] shorts = new short[n]; char[] chars = new char[n];
        byte[] bytes = new byte[n]; float[] floats = new float[n]; double[] doubles = new double[n]; String[] texts = new String[n];
        for (int i = 0; i < n; i++) {
            seed = seed * 6364136223846793005L + 1442695040888963407L;
            ints[i] = (int) (seed >> 20); longs[i] = seed; shorts[i] = (short) (seed >> 30); chars[i] = (char) (seed >> 30);
            bytes[i] = (byte) (seed >> 40); floats[i] = (float) seed / 7; doubles[i] = seed / 1e9; texts[i] = Long.toString(seed, 36);
        }
        floats[1] = Float.NaN; floats[2] = -0f; floats[3] = 0f; doubles[1] = Double.NaN; doubles[2] = -0.0; doubles[3] = 0.0; longs[4] = Long.MIN_VALUE; longs[5] = Long.MAX_VALUE;
        Arrays.sort(ints); Arrays.sort(longs); Arrays.sort(shorts); Arrays.sort(chars); Arrays.sort(bytes); Arrays.sort(floats); Arrays.sort(doubles); Arrays.sort(texts);
        System.out.println(Arrays.hashCode(ints) + " " + Arrays.hashCode(longs) + " " + Arrays.hashCode(shorts) + " " + Arrays.hashCode(chars)
            + " " + Arrays.hashCode(bytes) + " " + Arrays.hashCode(floats) + " " + Arrays.hashCode(doubles) + " " + Arrays.hashCode(texts));
        Arrays.sort(longs); Arrays.sort(bytes);
        System.out.println(longs[0] + " " + longs[n / 2] + " " + longs[n - 1] + " " + bytes[0] + " " + bytes[n - 1] + " " + Arrays.binarySearch(longs, longs[777]));
    }

    static void stores() {
        byte[] b = new byte[3]; short[] s = new short[3]; char[] c = new char[3]; int[] i = new int[3]; long[] l = new long[3];
        float[] f = new float[3]; double[] d = new double[3]; boolean[] z = new boolean[3]; Object[] o = new Object[3];
        for (int n = 0; n < 3; n++) {
            b[n] = (byte) (200 + n); s[n] = (short) (40000 + n); c[n] = (char) (-1 - n); i[n] = 1 << 31 - n; l[n] = 1L << 63 - n;
            f[n] = 1f / n; d[n] = -1d / n; z[n] = n % 2 == 0; o[n] = n == 1 ? null : "s" + n;
        }
        System.out.println(Arrays.toString(b) + Arrays.toString(s) + (int) c[0] + "," + (int) c[2] + Arrays.toString(i) + Arrays.toString(l));
        System.out.println(Arrays.toString(f) + Arrays.toString(d) + Arrays.toString(z) + Arrays.toString(o));
        b[0] += 100; s[1] *= 2; c[2]++; i[0]--; l[1] >>>= 60; f[2] += 0.25f; d[1] /= 3; z[0] ^= true; z[1] |= true;
        System.out.println(b[0] + " " + s[1] + " " + (int) c[2] + " " + i[0] + " " + l[1] + " " + f[2] + " " + d[1] + " " + z[0] + z[1]);
        int k = 0;
        i[k++] = i[k] = k + 5;
        System.out.println(Arrays.toString(i) + k);
    }

    static void limits() {
        int[] i = new int[2]; Object[] o = {1}; byte[] none = {}; long[][] l = new long[1][2];
        attempt("read 2", () -> hide(i[2]));
        attempt("read -1", () -> hide(i[-1]));
        attempt("write 5", () -> i[5] = 1);
        attempt("write MIN", () -> i[Integer.MIN_VALUE] = 1);
        attempt("objects 1", () -> o[1] = "x");
        attempt("objects MAX", () -> hide(o[Integer.MAX_VALUE]));
        attempt("empty", () -> none[0]++);
        attempt("inner", () -> l[0][2] = 1);
        attempt("outer", () -> l[1][0] = 1);
    }

    static void nulls() {
        int[] i = null; Object[] o = null; boolean[] z = null; double[][] d = new double[2][];
        attempt("length", () -> hide(i.length));
        attempt("load", () -> hide(i[0]));
        attempt("store", () -> i[0] = 1);
        attempt("aaload", () -> hide(o[0]));
        attempt("aastore", () -> o[0] = null);
        attempt("baload", () -> hide(z[0]));
        attempt("inner", () -> d[1][0] = 2);
        attempt("clone", () -> i.clone());
    }

    static void sizes() {
        int n = -1;
        attempt("int[-1]", () -> hide(new int[n]));
        attempt("String[-1]", () -> hide(new String[n]));
        attempt("int[2][-1]", () -> hide(new int[2][n]));
        attempt("int[0][-1]", () -> hide(new int[0][n]));
        attempt("int[-1][-5]", () -> hide(new int[n][-5]));
        attempt("long[MIN]", () -> hide(new long[Integer.MIN_VALUE]));
        attempt("int[2][-1][]", () -> hide(new int[2][n][]));
    }

    static void storeChecks() {
        Object[] strings = new String[2]; Object[] ints = new Integer[1]; Object[] shapes = new Shape[2]; Object[] rows = new int[2][];
        Object[] dots = new Dot[1]; Object[] objects = new Object[2]; Object[] grids = new Object[2][2]; Object[] runs = new Runnable[1];
        attempt("Integer in String[]", () -> strings[0] = 1);
        attempt("null in String[]", () -> strings[0] = null);
        attempt("String in String[]", () -> strings[1] = "ok");
        attempt("Long in Integer[]", () -> ints[0] = 1L);
        attempt("Dot in Shape[]", () -> shapes[0] = new Dot(1));
        attempt("String in Shape[]", () -> shapes[1] = "no");
        attempt("int[] in int[][]", () -> rows[0] = new int[1]);
        attempt("long[] in int[][]", () -> rows[0] = new long[1]);
        attempt("Box in Dot[]", () -> dots[0] = new Box(null));
        attempt("int[] in Object[]", () -> objects[0] = new int[1]);
        attempt("String[] in Object[][]", () -> grids[0] = new String[1]);
        attempt("int[] in Object[][]", () -> grids[0] = new int[1]);
        attempt("Object in Object[][]", () -> grids[1] = new Object());
        attempt("lambda in Runnable[]", () -> runs[0] = (Runnable) () -> {});
        attempt("bounds before store check", () -> strings[2] = 1);
    }

    static void dimensions() {
        int[][] a = new int[3][4]; a[2][3] = 7; a[1] = new int[] {9};
        int[][][] b = new int[2][3][]; b[1][2] = new int[] {1, 2};
        String[][] c = {{"a"}, {}, {"b", null}}; long[][][] d = new long[2][2][2]; d[1][1][1] = 1L << 40;
        char[][] e = new char[0][5]; Object f = new double[2][][]; boolean[][][][] g = new boolean[1][1][1][1];
        System.out.println(Arrays.deepToString(a) + Arrays.deepToString(b) + Arrays.deepToString(c) + Arrays.deepToString(d));
        System.out.println(e.length + " " + ((double[][][]) f)[1] + " " + g[0][0][0][0] + " " + a[0].length + a[1].length);
        int sum = 0;
        int[][] triangle = new int[6][];
        for (int i = 0; i < 6; i++) { triangle[i] = new int[i + 1]; for (int j = 0; j <= i; j++) sum += triangle[i][j] = i * j; }
        System.out.println(sum + " " + Arrays.toString(triangle[5]));
    }

    static void types() {
        Object[] all = {new int[0], new int[0][0], new String[0], new Dot[0][], new boolean[0], new Object[0], new byte[0][][], new long[0], new char[0], new short[0], new float[0], new double[0]};
        for (Object o : all)
            System.out.println(o.getClass().getName() + " " + (o instanceof Object[]) + (o instanceof int[]) + (o instanceof Object[][])
                + (o instanceof Cloneable) + (o instanceof java.io.Serializable) + (o instanceof Record[][]) + (o instanceof CharSequence[]));
        attempt("cast int[] to long[]", () -> hide((long[]) hide(new int[0])));
        attempt("cast String[] to Integer[]", () -> hide((Integer[]) hide(new String[0])));
        attempt("cast int[][] to Object[]", () -> hide((Object[]) hide(new int[0][])));
        attempt("cast int[][] to Object[][]", () -> hide((Object[][]) hide(new int[0][])));
        attempt("cast String to String[]", () -> hide((String[]) hide("s")));
        System.out.println(new int[0].getClass() == int[].class);
        System.out.println(new Dot[0].getClass().getComponentType() == Dot.class);
    }

    static void copies() {
        int[] a = {1, 2, 3, 4, 5}; int[] b = a.clone(); b[0] = 9; System.arraycopy(a, 0, a, 1, 4);
        System.out.println(Arrays.toString(a) + Arrays.toString(b) + a.equals(b));
        int[][] c = {{1}, {2}}; int[][] d = c.clone(); d[0][0] = 5; d[1] = null;
        System.out.println(Arrays.deepToString(c) + Arrays.deepToString(d));
        Object[] mixed = {"a", "b", 3, "d"}; String[] strings = new String[4];
        attempt("arraycopy store", () -> System.arraycopy(mixed, 0, strings, 0, 4));
        System.out.println(Arrays.toString(strings));
        attempt("arraycopy types", () -> System.arraycopy(a, 0, new long[5], 0, 1));
        attempt("arraycopy not an array", () -> System.arraycopy("a", 0, a, 0, 1));
        attempt("arraycopy long", () -> System.arraycopy(a, 3, a, 0, 3));
        attempt("arraycopy negative", () -> System.arraycopy(a, 0, a, 0, -1));
        attempt("arraycopy position", () -> System.arraycopy(a, -1, a, 0, 1));
        attempt("arraycopy overflow", () -> System.arraycopy(a, 1, a, 0, Integer.MAX_VALUE));
        attempt("arraycopy object limits", () -> System.arraycopy(mixed, 0, strings, 3, 2));
        attempt("arraycopy null", () -> System.arraycopy(null, 0, a, 0, 0));
    }

    static int step;
    static int next(String s) { System.out.print(s + ++step + " "); return step; }
    static int[] array(int n) { next("array"); return n < 0 ? null : new int[n]; }

    /** The operands are evaluated from left to right before anything is checked. */
    static void order() {
        try { array(-1)[next("index")] = next("value"); } catch (NullPointerException e) { System.out.println("null"); }
        try { array(1)[next("index")] = next("value"); } catch (ArrayIndexOutOfBoundsException e) { System.out.println("limit"); }
        try { array(1)[next("index")] = 1 / (step - step); } catch (ArithmeticException e) { System.out.println("zero"); }
        int[] a = {1, 2, 3}; int i = 0; a[i] = i = 2; System.out.println(Arrays.toString(a) + i);
        i = 0; a[i++] += a[i++] * 10 + i; System.out.println(Arrays.toString(a) + i);
    }
}

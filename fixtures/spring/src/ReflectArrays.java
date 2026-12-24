import java.lang.reflect.Array;
import java.util.Arrays;

/** java.lang.reflect.Array on reference, primitive and nested arrays, with every failure. */
public class ReflectArrays {
    interface Action { Object run(); }

    static void attempt(String label, Action action) {
        try {
            System.out.println(label + " = " + action.run());
        } catch (RuntimeException e) {
            System.out.println(label + " threw " + e.getClass().getName() + ": " + e.getMessage());
        }
    }

    static Object set(Object array, int index, Object value) {
        Array.set(array, index, value);
        return Array.get(array, index);
    }

    public static void main(String[] args) {
        Object[] arrays = {
            new boolean[] {true, false}, new byte[] {-1, 2}, new char[] {'a', 'b'},
            new short[] {-3, 4}, new int[] {5, -6}, new long[] {7L, 1L << 40},
            new float[] {1.5f, -2f}, new double[] {2.25, -0.0}, new String[] {"x", null},
            new int[][] {{1, 2}, {3}},
        };
        for (Object array : arrays) {
            Object first = Array.get(array, 0);
            System.out.println(array.getClass().getName() + " " + Array.getLength(array)
                + " " + first.getClass().getName());
        }
        for (int i = 0; i < 9; i++) System.out.println(Array.get(arrays[i], 0) + " " + Array.get(arrays[i], 1));

        System.out.println(set(new long[1], 0, (byte) -7));
        System.out.println(set(new double[1], 0, 'A'));
        System.out.println(set(new float[1], 0, 1L << 30));
        System.out.println(set(new int[1], 0, (short) 12));
        System.out.println(set(new Object[1], 0, "text"));
        System.out.println(set(new CharSequence[1], 0, "text"));
        System.out.println(set(new String[] {"old"}, 0, null));

        attempt("int from long", () -> set(new int[1], 0, 1L));
        attempt("int from null", () -> set(new int[1], 0, null));
        attempt("int from text", () -> set(new int[1], 0, "1"));
        attempt("boolean from int", () -> set(new boolean[1], 0, 1));
        attempt("text from int", () -> set(new String[1], 0, 1));
        attempt("get past end", () -> Array.get(new int[2], 2));
        attempt("get negative", () -> Array.get(new String[2], -1));
        attempt("set past end", () -> set(new String[2], 5, "a"));
        attempt("bad value past end", () -> set(new String[2], 5, 1));
        attempt("get of text", () -> Array.get("text", 0));
        attempt("set of text", () -> set("text", 0, 1));
        attempt("length of text", () -> Array.getLength("text"));
        attempt("length of null", () -> Array.getLength(null));
        attempt("get of null", () -> Array.get(null, 0));

        String[] made = (String[]) Array.newInstance(String.class, 2);
        made[1] = "made";
        System.out.println(Arrays.toString(made));
        int[] ints = (int[]) Array.newInstance(int.class, 3);
        ints[2] = 9;
        System.out.println(Arrays.toString(ints));
        System.out.println(Array.newInstance(int[].class, 2).getClass().getName());
        System.out.println(Array.newInstance(String[].class, 0).getClass().getName());
        System.out.println(Array.newInstance(boolean.class, new int[] {2, 3}).getClass().getName());
        long[][] grid = (long[][]) Array.newInstance(long.class, new int[] {2, 3});
        System.out.println(grid.length + " " + grid[1].length + " " + grid[1][2]);
        Object[][][] cube = (Object[][][]) Array.newInstance(Object[].class, 2, 1);
        System.out.println(cube.length + " " + cube[1].length + " " + cube[1][0]);
        attempt("negative length", () -> Array.newInstance(String.class, -1));
        attempt("negative dimension", () -> Array.newInstance(String.class, new int[] {1, -2}));
        attempt("no dimensions", () -> Array.newInstance(String.class, new int[0]));
        attempt("void array", () -> Array.newInstance(void.class, 1));
        attempt("null class", () -> Array.newInstance(null, 1));
        attempt("null dimensions", () -> Array.newInstance(String.class, (int[]) null));
    }
}

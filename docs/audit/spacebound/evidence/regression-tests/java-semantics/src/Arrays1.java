// Arrays: bounds-check and negative-size messages, null array access (helpful NPE
// messages, compiled without -g so locals are <localN>), covariance and
// ArrayStoreException, multi-dimensional arrays including partial dimensions,
// System.arraycopy overlap/type/bounds errors, and java.util.Arrays helpers.
import java.util.*;

public class Arrays1 {
    static volatile int VI;
    static int ri(int x) { VI = x; return VI; }
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    interface Action { void run() throws Throwable; }
    static void t(String label, Action a) {
        try { a.run(); p(label, "no exception"); } catch (Throwable e) { p(label, e); }
    }
    static int[] nullInts() { return null; }
    static Object[] nullObjs() { return null; }
    static int[][] grid;

    public static void main(String[] args) {
        int[] a = new int[3];
        long[] la = new long[3];
        String[] sa = new String[3];
        t("load 5", () -> System.out.println(a[ri(5)]));
        t("load -1", () -> System.out.println(a[ri(-1)]));
        t("store 3", () -> a[ri(3)] = 1);
        t("long store MIN", () -> la[ri(Integer.MIN_VALUE)] = 1);
        t("String load 3", () -> System.out.println(sa[ri(3)]));
        t("byte load", () -> System.out.println((new byte[0])[ri(0)]));
        t("char store", () -> (new char[2])[ri(2)] = 'x');
        t("boolean load", () -> System.out.println((new boolean[1])[ri(1)]));
        t("double inc", () -> (new double[1])[ri(1)]++);
        t("const index", () -> System.out.println(a[3]));
        t("negative size", () -> System.out.println(new int[ri(-1)].length));
        t("negative size obj", () -> System.out.println(new String[ri(-5)].length));
        t("negative size multi", () -> System.out.println(new int[ri(2)][ri(-3)].length));
        t("negative size multi first", () -> System.out.println(new int[ri(-2)][ri(-3)].length));
        t("zero size ok", () -> System.out.println(new int[ri(0)].length + " " + new int[0][5].length + " " + new int[3][0][2].length));
        t("null load", () -> { int[] n = nullInts(); System.out.println(n[0]); });
        t("null store", () -> { int[] n = nullInts(); n[0] = 1; });
        t("null length", () -> { int[] n = nullInts(); System.out.println(n.length); });
        t("null obj load", () -> { Object[] n = nullObjs(); System.out.println(n[1]); });
        t("null obj store", () -> { Object[] n = nullObjs(); n[1] = "x"; });
        t("null from method", () -> System.out.println(nullInts()[0]));
        t("null static field", () -> System.out.println(grid[0][0]));
        t("null inner", () -> { int[][] g = new int[2][]; System.out.println(g[1][0]); });
        t("null foreach", () -> { for (int x : nullInts()) System.out.println(x); });
        t("null clone", () -> System.out.println(nullInts().clone()));

        Object[] objs = new String[2];
        t("ArrayStore Integer->String[]", () -> objs[0] = Integer.valueOf(1));
        t("ArrayStore ok String", () -> objs[1] = "fine");
        t("ArrayStore null ok", () -> objs[1] = null);
        Number[] nums = new Integer[1];
        t("ArrayStore Double->Integer[]", () -> nums[0] = 1.5);
        Object[][] nested = new String[1][1];
        t("ArrayStore int[]->String[][] row", () -> nested[0] = new Object[1]);
        t("ArrayStore row ok", () -> nested[0] = new String[2]);
        Object[] ifaceArr = new Runnable[1];
        t("ArrayStore String->Runnable[]", () -> ifaceArr[0] = "s");
        Object[] arrOfArr = new int[1][];
        t("ArrayStore long[]->int[][]", () -> arrOfArr[0] = new long[1]);
        t("ArrayStore int[]->int[][] ok", () -> arrOfArr[0] = new int[1]);
        Comparable<?>[] cmp = new String[1];
        t("ArrayStore Integer->String[] via Comparable[]", () -> ((Object[]) cmp)[0] = 5);

        int[][][] m3 = new int[2][3][4];
        p("multi full", m3.length + " " + m3[1].length + " " + m3[1][2].length + " " + m3[1][2][3]);
        int[][][] mp = new int[2][3][];
        p("multi partial", mp.length + " " + mp[0].length + " " + mp[0][0]);
        long[][] jag = {{1}, {2, 3}, {}};
        p("jagged", Arrays.deepToString(jag) + " " + jag[1][1] + " " + jag[2].length);
        String[][] s2 = new String[2][2];
        s2[1][0] = "x";
        p("multi String", Arrays.deepToString(s2) + " " + s2.getClass().getName() + " " + s2[0].getClass().getName());
        Object[] mixed = {new int[]{1}, new String[]{"a"}, null, new Object[]{new double[]{2.5}}};
        p("deepToString mixed", Arrays.deepToString(mixed));
        char[][] cg = new char[2][3];
        cg[1][2] = 'z';
        p("char grid", (int) cg[0][0] + " " + cg[1][2] + " " + new String(cg[1], 2, 1));
        boolean[][] bg = new boolean[1][2];
        p("boolean grid", bg[0][1]);

        int[] src = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10};
        int[] ov = src.clone();
        System.arraycopy(ov, 0, ov, 2, 6);
        p("arraycopy overlap right", Arrays.toString(ov));
        ov = src.clone();
        System.arraycopy(ov, 3, ov, 1, 6);
        p("arraycopy overlap left", Arrays.toString(ov));
        Object[] oo = {"a", "b", "c", "d"};
        System.arraycopy(oo, 0, oo, 1, 3);
        p("arraycopy obj overlap", Arrays.toString(oo));
        t("arraycopy src bounds", () -> System.arraycopy(src, 5, new int[10], 0, 6));
        t("arraycopy dst bounds", () -> System.arraycopy(src, 0, new int[3], 1, 3));
        t("arraycopy negative len", () -> System.arraycopy(src, 0, new int[3], 0, -1));
        t("arraycopy negative srcPos", () -> System.arraycopy(src, -1, new int[3], 0, 1));
        t("arraycopy negative dstPos", () -> System.arraycopy(src, 0, new int[3], -2, 1));
        t("arraycopy type mismatch", () -> System.arraycopy(src, 0, new long[10], 0, 1));
        t("arraycopy not array src", () -> System.arraycopy("str", 0, new int[10], 0, 1));
        t("arraycopy not array dst", () -> System.arraycopy(src, 0, "str", 0, 1));
        t("arraycopy null src", () -> System.arraycopy(null, 0, new int[10], 0, 1));
        t("arraycopy null dst", () -> System.arraycopy(src, 0, null, 0, 1));
        t("arraycopy prim to obj", () -> System.arraycopy(src, 0, new Object[10], 0, 1));
        t("arraycopy obj to prim", () -> System.arraycopy(new Object[1], 0, new int[1], 0, 1));
        Object[] mixedObjs = {"a", "b", 3, "d"};
        String[] dstS = new String[4];
        t("arraycopy element mismatch", () -> System.arraycopy(mixedObjs, 0, dstS, 0, 4));
        p("partial copy before store failure", Arrays.toString(dstS));
        t("arraycopy zero len out of range pos", () -> System.arraycopy(src, 10, new int[1], 1, 0));
        t("arraycopy zero len past end", () -> System.arraycopy(src, 11, new int[1], 0, 0));
        t("arraycopy String[] to Object[] ok", () -> System.arraycopy(new String[]{"q"}, 0, new Object[1], 0, 1));
        t("arraycopy int[][] to Object[] ok", () -> System.arraycopy(new int[][]{{1}}, 0, new Object[1], 0, 1));

        int[] filled = new int[5];
        Arrays.fill(filled, 7);
        Arrays.fill(filled, 1, 3, -1);
        p("fill", Arrays.toString(filled));
        t("fill bad range", () -> Arrays.fill(filled, 3, 1, 0));
        t("fill out of range", () -> Arrays.fill(filled, 0, 6, 0));
        p("copyOf", Arrays.toString(Arrays.copyOf(filled, 7)) + " " + Arrays.toString(Arrays.copyOf(filled, 2)) + " " + Arrays.toString(Arrays.copyOfRange(filled, 3, 8)));
        Object[] co = Arrays.copyOf(new String[]{"a"}, 2, Object[].class);
        p("copyOf type", co.getClass().getSimpleName() + " " + Arrays.toString(co) + " " + Arrays.copyOf(new String[]{"z"}, 3).getClass().getSimpleName());
        t("copyOf negative", () -> Arrays.copyOf(filled, -1));
        t("copyOfRange bad", () -> Arrays.copyOfRange(filled, 4, 2));
        int[] us = {5, -3, 9, 0, -3, Integer.MIN_VALUE, Integer.MAX_VALUE, 2};
        Arrays.sort(us);
        p("sort int", Arrays.toString(us) + " " + Arrays.binarySearch(us, 9) + " " + Arrays.binarySearch(us, 1));
        double[] ud = {3.0, -0.0, Double.NaN, 0.0, -1.5, Double.NEGATIVE_INFINITY, Double.NaN, 1e-300};
        Arrays.sort(ud);
        p("sort double", Arrays.toString(ud) + " " + Arrays.binarySearch(ud, 0.0) + " " + Arrays.binarySearch(ud, -0.0));
        float[] uf = {Float.NaN, -0.0f, 0.0f, -1f};
        Arrays.sort(uf);
        p("sort float", Arrays.toString(uf));
        char[] uc = "hello world".toCharArray();
        Arrays.sort(uc);
        p("sort char", new String(uc));
        String[] us2 = {"pear", "Apple", "apple", "banana", "Banana", ""};
        Arrays.sort(us2);
        p("sort String", Arrays.toString(us2));
        Arrays.sort(us2, String.CASE_INSENSITIVE_ORDER);
        p("sort ci", Arrays.toString(us2));
        Arrays.sort(us2, Comparator.comparing(String::length).thenComparing(Comparator.reverseOrder()));
        p("sort comparator", Arrays.toString(us2));
        Integer[] boxed = new Integer[40];
        for (int i = 0; i < boxed.length; i++) boxed[i] = (i * 37) % 11;
        Arrays.sort(boxed, Collections.reverseOrder());
        p("sort boxed stable", Arrays.toString(boxed));
        int[] big = new int[1000];
        for (int i = 0; i < big.length; i++) big[i] = (i * 7919) % 1009 - 500;
        Arrays.sort(big);
        long chk = 0;
        for (int i = 0; i < big.length; i++) chk = chk * 31 + big[i];
        p("sort big", chk + " " + big[0] + " " + big[999]);
        p("parallelPrefix", Arrays.toString(prefix()));
        p("equals", Arrays.equals(new int[]{1, 2}, new int[]{1, 2}) + " " + Arrays.equals(new double[]{Double.NaN}, new double[]{Double.NaN}) + " " + Arrays.equals(new double[]{0.0}, new double[]{-0.0}) + " " + Arrays.equals((int[]) null, null) + " " + Arrays.deepEquals(new int[][]{{1}}, new int[][]{{1}}) + " " + Arrays.equals(new Object[]{new int[]{1}}, new Object[]{new int[]{1}}));
        p("compare/mismatch", Arrays.compare(new int[]{1, 2}, new int[]{1, 3}) + " " + Arrays.mismatch(new int[]{1, 2, 3}, new int[]{1, 2, 4}) + " " + Arrays.compare(new String[]{"a"}, new String[]{"a", "b"}));
        p("hashCode", Arrays.hashCode(new int[]{1, 2, 3}) + " " + Arrays.hashCode(new double[]{1.5, -0.0}) + " " + Arrays.deepHashCode(new Object[]{new int[]{1}, "a"}) + " " + Arrays.hashCode((long[]) null) + " " + Arrays.hashCode(new boolean[]{true, false}));
        List<Integer> asl = Arrays.asList(3, 1, 2);
        Collections.sort(asl);
        p("asList", asl + " " + asl.getClass().getName());
        t("asList add", () -> asl.add(4));
        String[] backing = {"x", "y"};
        List<String> view = Arrays.asList(backing);
        backing[0] = "changed";
        view.set(1, "set");
        p("asList view", view + " " + Arrays.toString(backing));
        p("stream", Arrays.stream(new int[]{1, 2, 3, 4}).map(x -> x * x).sum() + " " + Arrays.toString(Arrays.stream(new String[]{"b", "a"}).sorted().toArray()));
        p("setAll", Arrays.toString(setAll()));
        p("toString null", Arrays.toString((int[]) null) + " " + Arrays.toString(new Object[]{null, "a"}) + " " + Arrays.toString(new char[]{'h', 'i'}) + " " + Arrays.toString(new float[]{1.0f, Float.NaN}) + " " + Arrays.toString(new byte[]{-1}));
        int[] reuse = new int[ri(4)];
        for (int i = 0; i < reuse.length; i++) reuse[i] = i;
        int total = 0;
        for (int i = reuse.length - 1; i >= 0; i--) total = total * 10 + reuse[i];
        p("reverse loop", total);
    }
    static int[] prefix() { int[] x = {1, 2, 3, 4}; Arrays.parallelPrefix(x, Integer::sum); return x; }
    static long[] setAll() { long[] x = new long[4]; Arrays.setAll(x, i -> (long) i * i); return x; }
}

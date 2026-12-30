// Random inputs through String, StringBuilder, java.util.Arrays and hashing
// methods that the runtime may implement in C: surrogates, empty strings, edge
// indexes, regex fast paths, NaN and -0.0 ordering. One checksum per operation
// group and block.
import java.util.*;

public class StringArraysFuzz {
    static long seed = 7;
    static int next(int n) { seed = (seed * 0x5DEECE66DL + 0xBL) & ((1L << 48) - 1); return (int) ((seed >>> 17) % n); }
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static final String[] ALPHA = {"a", "b", "A", "B", " ", "\t", ",", ".", "\u0130", "i", "I", "\u00df", "\uD83D\uDE00", "\uD83D", "\uDE00",
            "\u03a3", "\u03c3", "\u03c2", "x", "|", "\\", "$", "[", "\u00b5", "\u212a", "\u2003", "\n", "\r", "0", "1"};

    static String rand(int max) {
        StringBuilder sb = new StringBuilder();
        int n = next(max + 1);
        for (int i = 0; i < n; i++) sb.append(ALPHA[next(ALPHA.length)]);
        return sb.toString();
    }
    static String tryOp(java.util.function.Supplier<Object> op) {
        try { Object r = op.get(); return r instanceof String[] a ? Arrays.toString(a) + a.length : String.valueOf(r); }
        catch (RuntimeException e) { return e.getClass().getSimpleName(); }
    }

    public static void main(String[] args) {
        Locale[] locales = {Locale.ROOT, Locale.US, new Locale("tr", "TR"), new Locale("lt"), new Locale("az"), Locale.GERMANY, Locale.of("el", "GR")};
        for (int block = 0; block < 6; block++) {
            long search = 0, edit = 0, cmp = 0, split = 0, cases = 0, builder = 0;
            for (int it = 0; it < 500; it++) {
                String s = rand(8), t = rand(3);
                int a = next(12) - 2, b = next(12) - 2;
                int cp = next(2) == 0 ? (t.isEmpty() ? 'a' : t.codePointAt(0)) : 0x1F600;
                search = 31 * search + tryOp(() -> s.indexOf(t) + " " + s.indexOf(t, a) + " " + s.lastIndexOf(t) + " " + s.lastIndexOf(t, a) + " "
                        + s.indexOf(cp) + " " + s.indexOf(cp, a) + " " + s.lastIndexOf(cp, a) + " " + s.contains(t) + " " + s.startsWith(t, a) + " " + s.endsWith(t)).hashCode();
                edit = 31 * edit + tryOp(() -> s.substring(Math.max(a, 0), Math.max(b, 0))).hashCode();
                edit = 31 * edit + tryOp(() -> s.replace(t, "-") + s.replace('a', 'b') + s.concat(t) + s.strip() + "|" + s.trim() + "|" + s.stripLeading() + "|" + s.stripTrailing() + "|" + s.isBlank()).hashCode();
                edit = 31 * edit + tryOp(() -> s.repeat(Math.max(0, a / 3)) + s.codePointCount(0, s.length()) + " " + s.hashCode() + " " + Arrays.hashCode(s.toCharArray()) + " " + s.chars().sum() + " " + s.codePoints().count()).hashCode();
                edit = 31 * edit + tryOp(() -> s.lines().map(x -> "<" + x + ">").reduce("", String::concat) + s.indent(2) + s.stripIndent() + "|" + s.translateEscapes()).hashCode();
                cmp = 31 * cmp + tryOp(() -> Integer.signum(s.compareTo(t)) + " " + s.compareTo(t) + " " + s.compareToIgnoreCase(t) + " " + s.equalsIgnoreCase(t) + " " + s.regionMatches(true, a, t, 0, b) + " " + s.regionMatches(a, t, 0, b)).hashCode();
                String sep = new String[]{",", ".", "|", "", " ", "\\.", "[ab]", "a", "\\s+", "x*", "$", "\\", "\uD83D", "aa"}[next(14)];
                int limit = next(5) - 2;
                split = 31 * split + tryOp(() -> s.split(sep)).hashCode();
                split = 31 * split + tryOp(() -> s.split(sep, limit)).hashCode();
                split = 31 * split + tryOp(() -> s.replaceAll("[a" + "b]+", "#") + s.replaceFirst("\\s", "_") + s.matches("[\\w\\s]*") + String.join("/", s.split("(?=a)"))).hashCode();
                Locale loc = locales[next(locales.length)];
                cases = 31 * cases + tryOp(() -> s.toUpperCase(loc) + "|" + s.toLowerCase(loc) + "|" + (s + "\u03a3").toLowerCase(loc) + "|" + s.toUpperCase() + "|" + s.toLowerCase()).hashCode();
                builder = 31 * builder + tryOp(() -> {
                    StringBuilder sb = new StringBuilder(s);
                    sb.insert(Math.max(0, Math.min(a, sb.length())), t).reverse();
                    sb.append(cp).appendCodePoint(cp).append((char) 0xD800).append(1.5f).append(-0.0).append(Long.MIN_VALUE);
                    sb.setLength(Math.max(0, sb.length() - b));
                    return sb.indexOf(t) + " " + sb.lastIndexOf(t) + " " + sb + sb.reverse() + sb.compareTo(new StringBuilder(t)) + " " + sb.codePointCount(0, sb.length());
                }).hashCode();
            }
            p("block " + block, search + " " + edit + " " + cmp + " " + split + " " + cases + " " + builder);
        }
        // Sorting and searching with the float total order, and stable sorting.
        long arr = 0;
        double[] specials = {0.0, -0.0, Double.NaN, Double.longBitsToDouble(0x7ff0000000000001L), Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY, 1, -1, 0.5};
        for (int it = 0; it < 300; it++) {
            int n = next(60);
            double[] d = new double[n];
            float[] f = new float[n];
            int[] ia = new int[n];
            long[] la = new long[n];
            char[] ca = new char[n];
            byte[] ba = new byte[n];
            short[] sa = new short[n];
            Integer[] boxed = new Integer[n];
            String[] sts = new String[n];
            for (int i = 0; i < n; i++) {
                d[i] = next(2) == 0 ? specials[next(specials.length)] : next(100) - 50;
                f[i] = (float) d[i];
                ia[i] = next(2) == 0 ? (next(2) == 0 ? Integer.MIN_VALUE : Integer.MAX_VALUE) : next(100) - 50;
                la[i] = (long) ia[i] * next(1000);
                ca[i] = (char) next(70000);
                ba[i] = (byte) next(256);
                sa[i] = (short) next(70000);
                boxed[i] = next(1000);
                sts[i] = rand(3);
            }
            Arrays.sort(d); Arrays.sort(f); Arrays.sort(ia); Arrays.sort(la); Arrays.sort(ca); Arrays.sort(ba); Arrays.sort(sa);
            arr = 31 * arr + Arrays.toString(d).hashCode() + Arrays.toString(f).hashCode() + Arrays.hashCode(ia) + Arrays.hashCode(la)
                    + Arrays.hashCode(ca) + Arrays.hashCode(ba) + Arrays.hashCode(sa) + Arrays.hashCode(d) + Arrays.hashCode(f);
            double key = specials[next(specials.length)];
            arr = 31 * arr + Arrays.binarySearch(d, key) + Arrays.binarySearch(f, (float) key) * 100 + Arrays.binarySearch(ia, next(100) - 50) * 10000;
            double[] d2 = d.clone();
            if (n > 0) d2[next(n)] = specials[next(specials.length)];
            arr = 31 * arr + (Arrays.equals(d, d2) ? 1 : 0) + Arrays.compare(d, d2) * 3 + Arrays.mismatch(d, d2) * 7;
            Arrays.sort(boxed, Comparator.comparingInt(x -> x % 10));
            arr = 31 * arr + Arrays.toString(boxed).hashCode();
            Arrays.sort(sts);
            arr = 31 * arr + Arrays.toString(sts).hashCode() + Arrays.binarySearch(sts, "a");
            List<String> l = new ArrayList<>(Arrays.asList(sts));
            l.sort(String.CASE_INSENSITIVE_ORDER);
            Collections.reverse(l);
            arr = 31 * arr + l.hashCode();
        }
        p("arrays", arr);
        double[] big = new double[20000];
        for (int i = 0; i < big.length; i++) big[i] = next(3) == 0 ? specials[next(specials.length)] : next(1000000) / 7.0 - 50000;
        Arrays.parallelSort(big);
        p("parallel sort", Arrays.hashCode(big));
        p("hashes", Double.hashCode(Double.NaN) + " " + Double.valueOf(-0.0).hashCode() + " " + Float.hashCode(Float.intBitsToFloat(0x7fc00001)) + " " + Long.hashCode(-1L) + " " + Boolean.hashCode(true) + " " + Objects.hash((Object) null) + " " + List.of("a", 1, 2L, 'c', 1.5).hashCode() + " " + Map.of("k", "v").hashCode() + " " + "\uD83D\uDE00".hashCode());
    }
}

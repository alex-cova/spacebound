/**
 * Counted loops at the edges that strip mining has to keep: bounds at
 * MAX_VALUE, steps above 1, counters that wrap, breaks, exceptions out of the
 * loop, nested loops, array lengths as bounds and empty ranges.
 */
public class LoopEdges {
    static int sum(int[] a) {
        int s = 0;
        for (int i = 0; i < a.length; i++) s += a[i];
        return s;
    }

    static long sumTo(int n) {
        long s = 0;
        for (int i = 0; i < n; i++) s += i;
        return s;
    }

    static long sumFrom(int from, int to, int[] seen) {
        long s = 0;
        for (int i = from; i < to; i++) {
            s += i;
            seen[0]++;
        }
        return s;
    }

    static long longs(long from, long to) {
        long s = 0;
        for (long i = from; i < to; i++) s ^= i * 31;
        return s;
    }

    // 2147483646 - 2 + 1 >= the bound, so the counter stays below it.
    static int stepTwo(int from) {
        int count = 0;
        for (int i = from; i < Integer.MAX_VALUE - 1; i += 2) count++;
        return count;
    }

    static int stepSeven(int from) {
        int count = 0;
        for (int i = from; i < 1_000_000; i += 7) count += i & 3;
        return count;
    }

    // The counter wraps: the JVM goes on from MIN_VALUE.
    static int wraps() {
        int count = 0;
        int last = 0;
        for (int i = Integer.MAX_VALUE - 10; i < Integer.MAX_VALUE; i += 3) {
            last = i;
            if (++count > 100) break;
        }
        return count * 31 + last;
    }

    static int upToMax() {
        int count = 0;
        for (int i = Integer.MAX_VALUE - 3000; i < Integer.MAX_VALUE; i++) count++;
        return count;
    }

    static int breaks(int[] a, int stop) {
        int i = 0;
        for (; i < a.length; i++) {
            if (a[i] == stop) break;
        }
        return i;
    }

    static int reads(int[] a, int n) {
        int s = 0;
        for (int i = 0; i < n; i++) s += a[i];
        return s;
    }

    static int divides(int[] a, int d) {
        int s = 0;
        for (int i = 0; i < a.length; i++) s += a[i] / (d - i);
        return s;
    }

    static long nested(int n, int m) {
        long s = 0;
        for (int i = 0; i < n; i++) {
            for (int j = 0; j < m; j++) s += (long) i * j;
        }
        return s;
    }

    static int inclusive(int n) {
        int count = 0;
        for (int i = 0; i <= n; i++) count++;
        return count;
    }

    static int down(int n) {
        int count = 0;
        for (int i = n; i > 0; i--) count += i;
        return count;
    }

    static int writes(int[] a, int k) {
        for (int i = 0; i < a.length; i++) a[i] = i * k;
        return a[a.length - 1];
    }

    // The first loop leaves straight to the header of the second.
    static long twoLoops(int n, int m) {
        long s = 0;
        int i = 0;
        for (; i < n; i++) s += i;
        for (; i < m; i++) s += 2L * i;
        return s * 31 + i;
    }

    static int field;

    static int statics(int n) {
        for (int i = 0; i < n; i++) field += i;
        return field;
    }

    public static void main(String[] args) {
        int[] a = new int[2_500_001];
        for (int i = 0; i < a.length; i++) a[i] = i % 1000;
        System.out.println("sum " + sum(a) + " " + sum(new int[0]));
        System.out.println("sumTo " + sumTo(3_000_007) + " " + sumTo(0) + " " + sumTo(-5) + " " + sumTo(1));
        int[] seen = new int[1];
        System.out.println("sumFrom " + sumFrom(-2_000_000, 1_500_003, seen) + " " + seen[0] + " "
                + sumFrom(10, 10, seen) + " " + sumFrom(10, 3, seen) + " " + seen[0]);
        System.out.println("longs " + longs(Long.MAX_VALUE - 5000, Long.MAX_VALUE) + " "
                + longs(Long.MIN_VALUE, Long.MIN_VALUE + 2003) + " " + longs(-1_000_000L, 1_000_000L));
        System.out.println("stepTwo " + stepTwo(Integer.MAX_VALUE - 5001) + " " + stepTwo(Integer.MAX_VALUE - 2)
                + " " + stepTwo(Integer.MAX_VALUE - 1));
        System.out.println("stepSeven " + stepSeven(0) + " " + stepSeven(-3_000_000) + " " + stepSeven(999_999));
        System.out.println("wraps " + wraps());
        System.out.println("upToMax " + upToMax());
        System.out.println("breaks " + breaks(a, 999) + " " + breaks(a, 5000));
        try {
            System.out.println(reads(a, a.length + 1));
        } catch (ArrayIndexOutOfBoundsException e) {
            System.out.println("reads " + e.getMessage());
        }
        try {
            // Not a literal null: Linux clang 17 crashes in deadargelim at -O2
            // on a call of a method with an array loop with a constant null
            // (also without the Java IR; see RT-009 in the audit notes).
            int[] none = args.length > 1000 ? a : null;
            System.out.println(sum(none));
        } catch (NullPointerException e) {
            System.out.println("null array");
        }
        try {
            System.out.println(divides(new int[3000], 1500));
        } catch (ArithmeticException e) {
            System.out.println("divides " + e.getMessage());
        }
        System.out.println("nested " + nested(1500, 1700) + " " + nested(3, 0));
        System.out.println("inclusive " + inclusive(2_000_000) + " " + inclusive(-1));
        System.out.println("down " + down(5000));
        System.out.println("writes " + writes(new int[1_000_003], 3));
        System.out.println("statics " + statics(2_000_000));
        System.out.println("twoLoops " + twoLoops(3_000_000, 5_000_000) + " " + twoLoops(5, 3) + " "
                + twoLoops(0, 2500) + " " + twoLoops(1999, 2001));
    }
}

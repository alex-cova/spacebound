// Control flow: labeled break/continue across nested loops and switches, do-while
// with continue, comma updates, switch inside loops, monitors released on exceptions
// (checked by another thread acquiring the lock), exceptions inside catch and finally,
// return inside finally in loops, recursion (mutual and deep), and large methods with
// many locals and branches.
public class ControlFlow {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static final Object LOCK = new Object();

    static String labeled() {
        StringBuilder sb = new StringBuilder();
        outer:
        for (int i = 0; i < 5; i++) {
            inner:
            for (int j = 0; j < 5; j++) {
                if (j == 3) continue outer;
                if (i == 3) break outer;
                switch (j) {
                    case 1: continue inner;
                    case 2: sb.append('[').append(i).append(j).append(']'); break;
                    default: sb.append(i).append(j).append(' ');
                }
            }
        }
        return sb.toString();
    }
    static String doWhile() {
        StringBuilder sb = new StringBuilder();
        int i = 0;
        do {
            i++;
            if (i % 2 == 0) continue;
            sb.append(i);
        } while (i < 9);
        for (int a = 0, b = 10; a < b; a += 2, b -= 3) sb.append('|').append(a).append(',').append(b);
        int k = 0;
        while (true) { if (++k > 4) break; }
        sb.append(" k=").append(k);
        block: { if (k > 0) break block; sb.append("never"); }
        return sb.toString();
    }
    static int syncThrow(int n) {
        synchronized (LOCK) {
            if (n > 0) throw new IllegalStateException("in sync " + n);
            return n;
        }
    }
    static synchronized void syncMethodThrow() { throw new UnsupportedOperationException("sync method"); }
    static String catchThrows() {
        try {
            try { throw new IllegalArgumentException("first"); }
            catch (IllegalArgumentException e) { throw new IllegalStateException("from catch", e); }
            finally { System.out.println("  inner finally"); }
        } catch (IllegalStateException e) { return e.getMessage() + " cause=" + e.getCause().getMessage(); }
    }
    @SuppressWarnings("finally")
    static int finallyInLoop() {
        int r = 0;
        for (int i = 0; i < 10; i++) {
            try {
                if (i == 5) return r;
                r += i;
            } finally {
                if (i == 7) return -1;
                r += 100;
            }
        }
        return r;
    }
    static boolean isEven(int n) { return n == 0 || isOdd(n - 1); }
    static boolean isOdd(int n) { return n != 0 && isEven(n - 1); }
    static long ackermann(long m, long n) { return m == 0 ? n + 1 : n == 0 ? ackermann(m - 1, 1) : ackermann(m - 1, ackermann(m, n - 1)); }
    static int manyLocals(int seed) {
        int a = seed, b = a * 3, c = b ^ a, d = c + 7, e = d * d, f = e - b, g = f >> 2, h = g | a, i = h & 0xFFFF, j = i + c;
        long k = (long) j * e, l = k ^ (k >>> 7), m = l + a;
        double x = m / 3.0, y = x * x, z = Math.sqrt(Math.abs(y));
        float q = (float) z, r = q / 7f;
        for (int t = 0; t < 10; t++) {
            if ((a + t) % 3 == 0) b += t; else if ((b + t) % 5 == 0) c -= t; else d ^= t;
            switch ((c + t) & 3) { case 0: e += a; break; case 1: f -= b; break; case 2: g *= 3; break; default: h++; }
        }
        return a + b + c + d + e + f + g + h + i + j + (int) (k + l + m) + (int) x + (int) r;
    }

    public static void main(String[] args) throws Exception {
        p("labeled", labeled());
        p("doWhile/for", doWhile());
        for (int n = 1; n <= 3; n++) {
            try { syncThrow(n); } catch (IllegalStateException e) { p("sync throw", e.getMessage()); }
        }
        try { syncMethodThrow(); } catch (UnsupportedOperationException e) { p("sync method throw", e.getMessage()); }
        Thread t = new Thread(() -> {
            synchronized (LOCK) { p("other thread got LOCK", true); }
            synchronized (ControlFlow.class) { p("other thread got class monitor", true); }
        });
        t.start();
        t.join();
        p("Thread.holdsLock", Thread.holdsLock(LOCK));
        synchronized (LOCK) { synchronized (LOCK) { p("nested holdsLock", Thread.holdsLock(LOCK)); } }
        p("catch throws", catchThrows());
        p("finally in loop", finallyInLoop());
        p("mutual recursion", isEven(1000) + " " + isOdd(777));
        p("ackermann(2,3)", ackermann(2, 3));
        p("many locals", manyLocals(12345) + " " + manyLocals(-7));
        int total = 0;
        for (int i = 0; i < 100; i++) {
            switch (i % 7) {
                case 0 -> total += 1;
                case 1, 2 -> total += 2;
                case 3 -> { if (i > 50) continue; total += 3; }
                default -> { total -= 1; }
            }
            if (i == 90) break;
        }
        p("switch in loop", total);
        long collatzMax = 0;
        for (long n = 1; n < 10000; n++) {
            long v = n, steps = 0;
            while (v != 1) { v = (v & 1) == 0 ? v >> 1 : 3 * v + 1; steps++; }
            if (steps > collatzMax) collatzMax = steps;
        }
        p("collatz", collatzMax);
    }
}

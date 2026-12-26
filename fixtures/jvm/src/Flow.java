import java.util.ArrayList;
import java.util.List;

/** Branches, switches of every kind, and the ways control leaves a try statement. */
public class Flow {
    enum Color { RED, GREEN { @Override String mark() { return "g!"; } }, BLUE; String mark() { return name(); } }
    sealed interface Node permits Leaf, Pair {}
    record Leaf(int value) implements Node {}
    record Pair(Node left, Node right) implements Node {}

    static StringBuilder log = new StringBuilder();
    static int log(Object o) { log.append(o).append(' '); return log.length(); }
    static void flush(String name) { System.out.println(name + ": " + log); log.setLength(0); }

    public static void main(String[] args) {
        tables();
        lookups();
        strings();
        enums();
        patterns();
        loops();
        finallys();
        nested();
        implicit();
        returns();
        locals();
        deep();
        sync();
    }

    static String table(int i) {
        switch (i) {
            case -2: return "a";
            case -1: case 0: return "b";
            case 1: i++;
            case 2: return "c" + i;
            case 4: break;
            default: return "d";
        }
        return "e";
    }

    static void tables() {
        for (int i : new int[] {-3, -2, -1, 0, 1, 2, 3, 4, 5, Integer.MIN_VALUE, Integer.MAX_VALUE}) log(table(i));
        for (int i : new int[] {Integer.MAX_VALUE - 2, Integer.MAX_VALUE - 1, Integer.MAX_VALUE, Integer.MIN_VALUE, 0})
            log(switch (i) { case Integer.MAX_VALUE - 2 -> "x"; case Integer.MAX_VALUE - 1 -> "y"; case Integer.MAX_VALUE -> "z"; default -> "-"; });
        for (int i : new int[] {Integer.MIN_VALUE, Integer.MIN_VALUE + 1, Integer.MIN_VALUE + 2, Integer.MAX_VALUE, 0})
            log(switch (i) { case Integer.MIN_VALUE -> "x"; case Integer.MIN_VALUE + 1 -> "y"; default -> "-"; });
        flush("tableswitch");
    }

    static void lookups() {
        for (int i : new int[] {Integer.MIN_VALUE, -1000, 0, 7, 100000, Integer.MAX_VALUE, 8, -1})
            log(switch (i) { case Integer.MIN_VALUE -> 1; case -1000 -> 2; case 0 -> 3; case 7 -> 4; case 100000 -> 5; case Integer.MAX_VALUE -> 6; default -> 0; });
        for (char c : "a\0\uffffz".toCharArray()) log(switch (c) { case 'a' -> 1; case '\0' -> 2; case '\uffff' -> 3; default -> 4; });
        for (byte b : new byte[] {-128, 127, 0}) switch (b) { case -128: log("min"); break; case 127: log("max"); }
        flush("lookupswitch");
    }

    static void strings() {
        for (String s : new String[] {"Aa", "BB", "", "AaAa", "BBBB", "AaBB", "x"})
            log(switch (s) { case "Aa" -> 1; case "BB" -> 2; case "" -> 3; case "AaAa", "BBBB" -> 4; case "AaBB" -> 5; default -> 6; });
        try { String none = null; switch (none) { case "a": log("?"); } } catch (NullPointerException e) { log("null"); }
        flush("strings");
    }

    static void enums() {
        for (Color c : Color.values()) log(switch (c) { case RED -> "r" + c.ordinal(); case GREEN -> c.mark(); case BLUE -> { try { yield c.mark(); } finally { log("fin"); } } });
        try { Color none = null; switch (none) { case RED: log("?"); } } catch (NullPointerException e) { log("null"); }
        flush("enums");
    }

    static int sum(Node n) {
        return switch (n) { case Leaf(var v) -> v; case Pair(Leaf(var a), Leaf(var b)) when a == b -> 2 * a + 1000; case Pair(var l, var r) -> sum(l) + sum(r); };
    }

    static String kind(Object o) {
        return switch (o) {
            case null -> "null"; case Integer i when i > 10 -> "big " + i; case Integer i -> "int " + i; case String s when s.isEmpty() -> "empty";
            case String s -> s; case int[] a -> "ints " + a.length; case Color c when c == Color.RED -> "red"; case Color c -> "color " + c; case List<?> l -> "list " + l.size(); default -> "other";
        };
    }

    static void patterns() {
        log(sum(new Pair(new Leaf(3), new Pair(new Leaf(4), new Leaf(4)))));
        for (Object o : new Object[] {null, 11, 10, "", "text", new int[3], Color.RED, Color.BLUE, new ArrayList<>(List.of(1)), 1L}) log(kind(o));
        try { log(sum(new Pair(null, null))); } catch (MatchException e) { log("match"); } catch (NullPointerException e) { log("npe"); }
        flush("patterns");
    }

    static void loops() {
        outer:
        for (int i = 0; ; i++) {
            for (int j = 0; j < 5; j++) {
                if (j == 3) continue outer;
                if (i == 2 && j == 1) break outer;
                if ((i + j) % 2 == 0 ^ j > 1) continue;
                log(i * 10 + j);
            }
        }
        int n = 0;
        do { n += n < 5 ? 2 : 3; if (n == 7) continue; log(n); } while (n < 12);
        long k = 1L << 33; while (k > 1L << 30) { k >>= 1; log(k == 1L << 31); }
        for (double d = 0; d != 1.25; d += 0.25) log(d);
        flush("loops");
    }

    @SuppressWarnings("finally")
    static int fin(int mode) {
        int x = 1;
        try {
            log("try" + mode);
            if (mode == 0) return x;
            if (mode == 1) throw new IllegalStateException("one");
            if (mode == 2) return x / (mode - 2);
            x = 5;
        } catch (IllegalStateException e) {
            x = 2;
            log(e.getMessage());
            if (mode == 1) return x++;
        } finally {
            x += 10;
            log("fin" + x);
            if (mode == 2) return x;
        }
        return x;
    }

    static void finallys() {
        for (int i = 0; i < 4; i++) log(fin(i));
        for (int i = 0; i < 3; i++) { try { if (i == 1) continue; if (i == 2) break; log("body"); } finally { log("f" + i); } }
        flush("finally");
    }

    static class Res implements AutoCloseable {
        final String name; final boolean bad;
        Res(String name, boolean bad) { this.name = name; this.bad = bad; log("open" + name); }
        @Override public void close() { log("close" + name); if (bad) throw new IllegalStateException("close" + name); }
    }

    static void nested() {
        try { try { throw new RuntimeException("a"); } finally { log("f1"); try { throw new Error("b"); } catch (Error e) { log(e.getMessage()); } } }
        catch (RuntimeException e) { log(e.getMessage()); }
        try (Res a = new Res("A", true); Res b = new Res("B", true)) { log("in"); throw new RuntimeException("body"); }
        catch (RuntimeException e) { log(e.getMessage()); for (Throwable t : e.getSuppressed()) log(t.getMessage()); }
        try (Res a = null; Res b = new Res("C", false)) { log("in"); }
        try { try { throw new java.io.IOException("io"); } catch (java.io.IOException | IllegalStateException e) { throw new RuntimeException(e); } }
        catch (Exception e) { log(e + " / " + e.getCause()); }
        flush("nested");
    }

    static void implicit() {
        Object o = "s"; int zero = 0; int[] a = new int[1]; String none = null;
        for (int i = 0; i < 8; i++) {
            int state = i;
            try {
                switch (i) {
                    case 0: log(1 / zero); break;
                    case 1: log(1L % zero); break;
                    case 2: log((Integer) o); break;
                    case 3: log(a[state = 1]); break;
                    case 4: log(none.length()); break;
                    case 5: log(new int[state = -1]); break;
                    case 6: Object[] s = new String[1]; s[0] = 1; break;
                    case 7: throw null;
                }
            } catch (ArithmeticException | ClassCastException | IndexOutOfBoundsException e) {
                log(e.getClass().getSimpleName() + state);
            } catch (RuntimeException e) {
                log("other" + e.getClass().getSimpleName() + state);
            }
        }
        flush("implicit");
    }

    static long wide(int a, long b, float c, double d, byte e, char f, short g, boolean h, Object i) {
        return a + b + (long) c + (long) d + e + f + g + (h ? 1 : 0) + (i == null ? 1000 : 0);
    }

    static byte b(int x) { return (byte) x; }
    static char c(int x) { return (char) x; }
    static short s(int x) { return (short) x; }
    static boolean z(int x) { return x > 0; }

    static void returns() {
        log(wide(1, 1L << 40, 2.9f, -3.9, (byte) 200, 'a', (short) 40000, true, null));
        log(b(200)); log((int) c(-1)); log(s(40000)); log(z(1)); log(b(-129) + c(65536 + 65) + s(65535));
        flush("returns");
    }

    /** Variables whose slots change type, and more of them than one byte counts. */
    static void locals() {
        { int a = 1; long b = 2; log(a + b); } { double a = 1.5; log(a); } { String a = "s"; int b = 7; float c = 2; log(a + b + c); }
        long l0=0,l1=1,l2=2,l3=3,l4=4,l5=5,l6=6,l7=7,l8=8,l9=9,m0=0,m1=1,m2=2,m3=3,m4=4,m5=5,m6=6,m7=7,m8=8,m9=9,n0=0,n1=1,n2=2,n3=3,n4=4,n5=5,n6=6,n7=7,n8=8,n9=9;
        long o0=0,o1=1,o2=2,o3=3,o4=4,o5=5,o6=6,o7=7,o8=8,o9=9,p0=0,p1=1,p2=2,p3=3,p4=4,p5=5,p6=6,p7=7,p8=8,p9=9,q0=0,q1=1,q2=2,q3=3,q4=4,q5=5,q6=6,q7=7,q8=8,q9=9;
        double r0=0,r1=1,r2=2,r3=3,r4=4,r5=5,r6=6,r7=7,r8=8,r9=9,s0=0,s1=1,s2=2,s3=3,s4=4,s5=5,s6=6,s7=7,s8=8,s9=9,t0=0,t1=1,t2=2,t3=3,t4=4,t5=5,t6=6,t7=7,t8=8,t9=9;
        double u0=0,u1=1,u2=2,u3=3,u4=4,u5=5,u6=6,u7=7,u8=8,u9=9,v0=0,v1=1,v2=2,v3=3,v4=4,v5=5,v6=6,v7=7,v8=8,v9=9,w0=0,w1=1,w2=2,w3=3,w4=4,w5=5,w6=6,w7=7,w8=8,w9=9;
        long x0=0,x1=1,x2=2,x3=3,x4=4,x5=5,x6=6,x7=7,x8=8,x9=9; int big = 5; long far = 1L << 35; float half = 0.5f; double third = 1 / 3d; Object text = "t";
        for (int i = 0; i < 3; i++) { big += 1000; far++; half *= 3; third *= 3; text = text + "" + i; big -= 40000; }
        log(big); log(far); log(half); log(third); log(text);
        log(l9+m8+n7+o6+p5+q4+x3 + (long) (r9+s8+t7+u6+v5+w4) + l0+m1+n2+o3+p4+q5+x6);
        flush("locals");
    }

    static int depth(int n) { return n == 0 ? 0 : 1 + depth(n - 1); }
    static int unwind(int n) { try { if (n == 0) throw new RuntimeException("deep"); return unwind(n - 1); } finally { if (n % 250 == 0) log(n); } }

    static void deep() {
        log(depth(5000));
        try { unwind(1000); } catch (RuntimeException e) { log(e.getMessage()); }
        flush("deep");
    }

    static synchronized int locked(int n) { if (n == 0) throw new IllegalStateException(); return n; }

    static void sync() {
        Object lock = new Object();
        for (int i = 0; i < 2; i++) try { synchronized (lock) { log(Thread.holdsLock(lock)); log(locked(i)); } } catch (IllegalStateException e) { log(Thread.holdsLock(lock)); log(Thread.holdsLock(Flow.class)); }
        try { Object none = null; synchronized (none) { log("?"); } } catch (NullPointerException e) { log("null"); }
        flush("sync");
    }
}

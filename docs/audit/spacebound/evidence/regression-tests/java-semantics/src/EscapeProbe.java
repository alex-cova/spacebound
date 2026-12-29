// Escape-analysis probes for the whole-program stack-allocation pass (default and
// --release profiles; --dev skips it). Each case allocates a Cell in a method and lets
// it escape in a way that is easy to miss: through this in a constructor, a lambda or
// anonymous class stored in a static, an exception, a polymorphic call where only one
// implementation stores its argument, a default method, toString() called by string
// concatenation, equals() called by a HashMap, reflection, a VarHandle, an
// AtomicReference, System.arraycopy, ThreadLocal, an Iterator kept in a static, a
// varargs array kept by the callee, a result returned through several frames, and an
// exceptional path. After every case the stack is clobbered by deep recursion and
// garbage, then all cells are checked. A wrong value or a crash means a stack object
// outlived its frame.
import java.lang.invoke.*;
import java.lang.reflect.*;
import java.util.*;
import java.util.concurrent.atomic.*;
import java.util.function.*;

public class EscapeProbe {
    static final class Cell implements Cloneable {
        int v; long pad1 = 0x1111111111111111L, pad2 = 0x2222222222222222L; Object link;
        Cell(int v) { this.v = v; }
        public String toString() { return "Cell" + v; }
        Cell copy() { try { return (Cell) super.clone(); } catch (CloneNotSupportedException e) { throw new AssertionError(e); } }
    }
    static Object[] slot = new Object[64];
    static int checks;
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    static class SelfRegistering { static SelfRegistering last; final Cell c; SelfRegistering(Cell c) { this.c = c; last = this; } }
    static Supplier<Cell> storedLambda;
    static Runnable storedAnon;
    static class CellException extends RuntimeException { final Cell c; CellException(Cell c) { super("carrying"); this.c = c; } }
    interface Sink { void take(Cell c); }
    static class Keeper implements Sink { public void take(Cell c) { slot[10] = c; } }
    static class Dropper implements Sink { public void take(Cell c) { c.v++; c.v--; } }
    interface DefaultSink { default void keep(Cell c) { slot[11] = c; } }
    static class DefaultSinkImpl implements DefaultSink { }
    static class StoresSelfOnToString { final Cell c; StoresSelfOnToString(Cell c) { this.c = c; } public String toString() { slot[12] = this; return "S"; } }
    static class StoresSelfOnEquals { final Cell c; StoresSelfOnEquals(Cell c) { this.c = c; }
        public boolean equals(Object o) { slot[13] = this; return false; } public int hashCode() { return 1; } }
    static Map<Object, Object> map = new HashMap<>();
    static class FieldTarget { Object f; }
    static FieldTarget fieldTarget = new FieldTarget();
    static final VarHandle VH;
    static { try { VH = MethodHandles.lookup().findVarHandle(FieldTarget.class, "f", Object.class); } catch (Exception e) { throw new ExceptionInInitializerError(e); } }
    static AtomicReference<Object> atomic = new AtomicReference<>();
    static Object[] heapArray = new Object[4];
    static ThreadLocal<Object> tl = new ThreadLocal<>();
    static Iterator<Cell> keptIterator;
    static Object[] keptVarargs;
    static void keepVarargs(Object... xs) { keptVarargs = xs; }
    static List<Object> staticList = new ArrayList<>();
    static Cell deepest(int v) { return new Cell(v); }
    static Cell middle(int v) { Cell c = deepest(v); c.v += 0; return c; }
    static Cell top(int v) { return middle(v); }
    static class Wrapper { Cell inner; }
    static Wrapper makeWrapper(int v) { Wrapper w = new Wrapper(); w.inner = new Cell(v); return w; }
    static Object identity(Object o) { return o; }
    static Cell recursiveStore(int depth, Cell[] out) { Cell c = new Cell(1000 + depth); if (depth == 0) { out[0] = c; return c; } recursiveStore(depth - 1, out); return c; }
    static WeakHashMap<Object, Object> weak = new WeakHashMap<>();

    static void e0() { new SelfRegistering(new Cell(0)); }
    static void e1() { Cell c = new Cell(1); storedLambda = () -> c; }
    static void e2() { Cell c = new Cell(2); storedAnon = new Runnable() { public void run() { slot[2] = c; } }; }
    static void e3() { try { throw new CellException(new Cell(3)); } finally { } }
    static void e4(Sink s) { s.take(new Cell(4)); }
    static void e5() { new DefaultSinkImpl().keep(new Cell(5)); }
    static String e6() { return "x" + new StoresSelfOnToString(new Cell(6)); }
    static void e7() { map.put(new StoresSelfOnEquals(new Cell(70)), "a"); map.containsKey(new StoresSelfOnEquals(new Cell(7))); }
    static void e8() throws Exception { Cell c = new Cell(8); Method m = EscapeProbe.class.getDeclaredMethod("store8", Object.class); m.invoke(null, c); }
    static void store8(Object o) { slot[8] = o; }
    static void e9() { VH.set(fieldTarget, new Cell(9)); }
    static void e14() { atomic.set(new Cell(14)); }
    static void e15() { Object[] local = {new Cell(15)}; System.arraycopy(local, 0, heapArray, 1, 1); }
    static void e16() { tl.set(new Cell(16)); }
    static void e17() { List<Cell> l = new ArrayList<>(); l.add(new Cell(17)); keptIterator = l.iterator(); }
    static void e18() { keepVarargs(new Cell(18), "x"); }
    static void e19() { slot[19] = top(19); }
    static void e20() { slot[20] = makeWrapper(20); }
    static void e21() { slot[21] = identity(new Cell(21)); }
    static void e22(boolean fail) { Cell c = new Cell(22); try { if (fail) throw new IllegalStateException(); } catch (IllegalStateException e) { slot[22] = c; } }
    static void e23() { Cell c = new Cell(23); Consumer<Object> adder = staticList::add; adder.accept(c); }
    static void e24() { Cell a = new Cell(24); Cell b = new Cell(240); a.link = b; slot[24] = a.link; }
    static void e25() { Cell[] out = new Cell[1]; recursiveStore(5, out); slot[25] = out[0]; }
    static void e26() { Cell c = new Cell(26); Object o = c; if (o instanceof Cell cc) slot[26] = cc; }
    static void e27() { Cell c = new Cell(27); slot[27] = Objects.requireNonNull(c); }
    static void e28() { Cell c = new Cell(28); slot[28] = Optional.of(c).get(); }
    static void e29() { Cell c = new Cell(29); synchronized (c) { slot[29] = c; } }
    static void e30() { Cell c = new Cell(30); Object[] arr = new Object[]{c}; slot[30] = arr; }
    static void e31() throws Exception { Cell c = new Cell(31); Field f = FieldTarget.class.getDeclaredField("f"); FieldTarget t = new FieldTarget(); f.set(t, c); slot[31] = t; }
    static void e32() { Cell prev = null; for (int i = 0; i < 4; i++) { Cell c = new Cell(320 + i); c.link = prev; prev = c; } slot[32] = prev; }
    static void e33() { Cell c = new Cell(33); weak.put("k33", c); }
    static void e34() { Cell c = new Cell(34); Object[] box = {null}; Runnable r = () -> box[0] = c; r.run(); slot[34] = box[0]; }
    static void e35() { Cell c = new Cell(35); slot[35] = c.copy(); }
    static Thread t36;
    static void e36() throws Exception { Cell c = new Cell(36); t36 = new Thread(() -> slot[36] = c); t36.start(); }
    static void e37() { Cell c = new Cell(37); String s = String.valueOf(c); slot[37] = s; }

    static long clobber(int depth) {
        long[] big = new long[16];
        for (int i = 0; i < big.length; i++) big[i] = 0xDEADBEEFL * (depth + i);
        Cell junk = new Cell(-depth);
        junk.pad1 = -1;
        if (depth == 0) {
            long s = 0;
            for (int i = 0; i < 2000; i++) s += new Cell(-i).v + ("g" + i).length();
            return s + junk.v;
        }
        return clobber(depth - 1) + big[depth % 16] + junk.v;
    }
    static void check(String label, Object o, int expected) {
        checks++;
        String got;
        if (o instanceof Cell c) got = c.v + " " + Long.toHexString(c.pad1) + " " + Long.toHexString(c.pad2);
        else got = String.valueOf(o);
        String want = expected + " 1111111111111111 2222222222222222";
        p(label, got.equals(want) ? "ok" : "WRONG got [" + got + "] want [" + want + "]");
    }

    public static void main(String[] args) throws Exception {
        e0(); clobber(50); check("this in constructor", SelfRegistering.last.c, 0);
        e1(); clobber(50); check("lambda in static", storedLambda.get(), 1);
        e2(); clobber(50); storedAnon.run(); check("anonymous class in static", slot[2], 2);
        try { e3(); } catch (CellException ex) { clobber(50); check("exception field", ex.c, 3); }
        e4(new Dropper()); e4(new Keeper()); clobber(50); check("polymorphic sink", slot[10], 4);
        e5(); clobber(50); check("default method sink", slot[11], 5);
        p("toString result", e6()); clobber(50); check("toString stores this", ((StoresSelfOnToString) slot[12]).c, 6);
        e7(); clobber(50); check("equals stores this", ((StoresSelfOnEquals) slot[13]).c, 7);
        e9(); clobber(50); check("VarHandle set", fieldTarget.f, 9);
        e14(); clobber(50); check("AtomicReference", atomic.get(), 14);
        e15(); clobber(50); check("System.arraycopy", heapArray[1], 15);
        e16(); clobber(50); check("ThreadLocal", tl.get(), 16);
        e17(); clobber(50); check("kept iterator", keptIterator.next(), 17);
        e18(); clobber(50); check("kept varargs", keptVarargs[0], 18);
        e19(); clobber(50); check("result through frames", slot[19], 19);
        e20(); clobber(50); check("wrapper result", ((Wrapper) slot[20]).inner, 20);
        e21(); clobber(50); check("identity return", slot[21], 21);
        e22(false); e22(true); clobber(50); check("exceptional path", slot[22], 22);
        e23(); clobber(50); check("bound method ref add", staticList.get(0), 23);
        e24(); clobber(50); check("linked field", slot[24], 240);
        e25(); clobber(50); check("recursive out param", slot[25], 1000);
        e26(); clobber(50); check("pattern binding", slot[26], 26);
        e27(); clobber(50); check("requireNonNull", slot[27], 27);
        e28(); clobber(50); check("Optional", slot[28], 28);
        e29(); clobber(50); check("synchronized then stored", slot[29], 29);
        e30(); clobber(50); check("array initializer", ((Object[]) slot[30])[0], 30);
        e32(); clobber(50);
        Cell chain = (Cell) slot[32];
        StringBuilder sb = new StringBuilder();
        for (Cell c = chain; c != null; c = (Cell) c.link) sb.append(c.v).append(' ');
        p("loop chain", sb.toString().trim());
        e33(); clobber(50); check("WeakHashMap value", weak.get("k33"), 33);
        e34(); clobber(50); check("lambda writes captured array", slot[34], 34);
        e35(); clobber(50); check("clone", slot[35], 35);
        e36(); t36.join(); clobber(50); check("thread captured", slot[36], 36);
        e37(); clobber(50); p("String.valueOf", slot[37]);
        try { e8(); clobber(50); check("reflection invoke", slot[8], 8); } catch (Throwable t) { p("reflection invoke", "unavailable: " + t); }
        try { e31(); clobber(50); check("Field.set", ((FieldTarget) slot[31]).f, 31); } catch (Throwable t) { p("Field.set", "unavailable: " + t); }
        System.gc();
        clobber(100);
        int bad = 0;
        Object[] all = {SelfRegistering.last.c, storedLambda.get(), slot[2], slot[10], slot[11], fieldTarget.f, atomic.get(), heapArray[1], tl.get(), keptVarargs[0], slot[19], slot[21], slot[22]};
        int[] want = {0, 1, 2, 4, 5, 9, 14, 15, 16, 18, 19, 21, 22};
        for (int i = 0; i < all.length; i++) if (!(all[i] instanceof Cell c) || c.v != want[i] || c.pad1 != 0x1111111111111111L) bad++;
        p("after gc", bad == 0 ? "ok" : bad + " WRONG");
        p("checks", checks);
    }
}

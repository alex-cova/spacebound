import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import java.util.function.*;

/** Interfaces of a program whose methods a superclass of the JDK has. */
public class InterfaceSuper {
    interface Sized { int size(); boolean isEmpty(); void clear(); }
    static class L extends ArrayList<String> implements Sized { }
    static class M extends HashMap<String, String> implements Sized { }
    static class Q extends ConcurrentLinkedQueue<String> implements Sized { }
    static class P extends Properties implements Sized { }
    interface Numbered { long longValue(); double doubleValue(); byte byteValue(); }
    static class AL extends AtomicLong implements Numbered { }
    interface Bits { boolean get(); boolean compareAndSet(boolean a, boolean b); void lazySet(boolean v); boolean getAndSet(boolean v); }
    interface Arr { int length(); Object get(int i); void set(int i, String v); }
    static class RA extends AtomicReferenceArray<String> implements Arr { RA() { super(3); } }
    interface Rand { int nextInt(); int nextInt(int bound); void setSeed(long seed); long nextLong(); double nextDouble(); boolean nextBoolean(); }
    static class R extends Random implements Rand { }
    interface Out { void write(int b) throws java.io.IOException; void write(byte[] b, int o, int l); String toString(); int size(); void reset(); byte[] toByteArray(); }
    static class BO extends java.io.ByteArrayOutputStream implements Out { }
    interface Fut<T> { boolean complete(T v); T join(); boolean isDone(); T getNow(T v); }
    static class CF<T> extends CompletableFuture<T> implements Fut<T> { }
    interface Print { void println(String s); void print(Object o); void flush(); boolean checkError(); }
    static class PS extends java.io.PrintStream implements Print { PS() { super(System.out, true); } }
    interface Lock2 { void lock(); void unlock(); boolean tryLock(); boolean isLocked(); int getHoldCount(); }
    static class RL extends java.util.concurrent.locks.ReentrantLock implements Lock2 { }
    interface Queue2 { java.lang.ref.Reference<?> poll(); }
    static class RQ extends java.lang.ref.ReferenceQueue<Object> implements Queue2 { }
    interface Phantom { boolean refersTo(Object o); boolean isEnqueued(); Object get(); }
    static class PR extends java.lang.ref.PhantomReference<Object> implements Phantom { PR(Object o, java.lang.ref.ReferenceQueue<Object> q) { super(o, q); } }
    interface Timers { void cancel(); int purge(); }
    static class TI extends Timer implements Timers { TI() { super(true); } }
    interface Cal { long getTimeInMillis(); void setTimeInMillis(long m); int get(int f); }
    static class GC extends GregorianCalendar implements Cal { }
    interface Day { long getTime(); void setTime(long t); }
    static class DA extends Date implements Day { }

    public static void main(String[] args) throws Exception {
        for (Sized s : List.of(new L(), new M(), new Q(), new P())) {
            System.out.println(s.size() + " " + s.isEmpty());
            s.clear();
        }
        Numbered n = new AL();
        System.out.println(n.longValue() + " " + n.doubleValue() + " " + n.byteValue());
        Arr a = new RA();
        a.set(1, "x");
        System.out.println(a.length() + " " + a.get(1));
        Rand r = new R();
        r.setSeed(5);
        System.out.println(r.nextInt() + " " + r.nextInt(10) + " " + r.nextLong() + " " + r.nextDouble() + " " + r.nextBoolean());
        Out o = new BO();
        o.write(65);
        o.write(new byte[] {66, 67}, 0, 2);
        System.out.println(o + " " + o.size() + " " + o.toByteArray().length);
        o.reset();
        Fut<String> f = new CF<>();
        System.out.println(f.isDone() + f.getNow("later") + f.complete("v") + f.join());
        Print p = new PS();
        p.print(5);
        p.println("printed");
        p.flush();
        System.out.println(p.checkError());
        Lock2 l = new RL();
        l.lock();
        System.out.println(l.tryLock() + " " + l.isLocked() + " " + l.getHoldCount());
        l.unlock();
        RQ q = new RQ();
        System.out.println(((Queue2) q).poll());
        Object kept = new Object();
        Phantom ph = new PR(kept, q);
        System.out.println(ph.refersTo(kept) + " " + ph.isEnqueued() + " " + ph.get());
        Timers t = new TI();
        System.out.println(t.purge());
        t.cancel();
        Cal c = new GC();
        c.setTimeInMillis(0);
        System.out.println(c.getTimeInMillis() + " " + c.get(Calendar.YEAR));
        Day d = new DA();
        d.setTime(7);
        System.out.println(d.getTime());
        System.out.println(kept != null);
    }
}

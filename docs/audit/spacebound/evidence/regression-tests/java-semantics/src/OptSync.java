// run-timeout: 90
// Synchronization that an optimizer must keep: monitors on objects that never
// escape (wait/notify/holdsLock, IllegalMonitorStateException), loads of plain
// fields inside synchronized blocks in busy loops, reentrancy, monitors released
// by exceptions, synchronized methods of local objects, and loops that must let a
// collection or an interrupt through.
public class OptSync {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static final Object LOCK = new Object();
    static boolean done;
    static int counter;
    static final class Cell { int v; synchronized int inc() { return ++v; } synchronized boolean held() { return Thread.holdsLock(this); } }
    static final class Box { int v; boolean stop; }

    static String localMonitor() throws Exception {
        Object o = new Object();
        StringBuilder sb = new StringBuilder();
        try { o.wait(1); } catch (IllegalMonitorStateException e) { sb.append("IMSE "); }
        try { o.notify(); } catch (IllegalMonitorStateException e) { sb.append("IMSE "); }
        synchronized (o) {
            synchronized (o) {
                o.notifyAll();
                o.wait(1);
                sb.append(Thread.holdsLock(o)).append(' ');
            }
            sb.append(Thread.holdsLock(o)).append(' ');
        }
        sb.append(Thread.holdsLock(o));
        Cell c = new Cell();
        for (int i = 0; i < 1000; i++) c.inc();
        sb.append(" cell=").append(c.v).append(' ').append(c.held()).append(' ').append(Thread.holdsLock(c));
        Cell d = new Cell();
        try {
            synchronized (d) { d.v = 1; throw new IllegalStateException(); }
        } catch (IllegalStateException e) {
            sb.append(" released=").append(!Thread.holdsLock(d));
        }
        return sb.toString();
    }

    static int reentrant(Object o, int depth) {
        synchronized (o) { return depth == 0 ? (Thread.holdsLock(o) ? 1 : 0) : reentrant(o, depth - 1) + 1; }
    }

    static int spinPlainUnderLock(Box b) {
        int spins = 0;
        while (true) {
            synchronized (b) {
                if (b.stop) return b.v;
            }
            spins++;
            if (spins > 2_000_000_000) return -1;
        }
    }

    static long spinVolatileAndGc() throws Exception {
        final Box b = new Box();
        Thread worker = new Thread(() -> {
            long x = 0;
            while (true) {
                synchronized (b) { if (b.stop) break; }
                x++;
            }
            b.v = x > 0 ? 1 : 2;
        });
        worker.start();
        for (int i = 0; i < 5; i++) {
            System.gc();
            Thread.sleep(5);
        }
        synchronized (b) { b.stop = true; }
        worker.join();
        return b.v;
    }

    static volatile boolean stopFlag;
    static long tight;
    static long tightLoopWithGc() throws Exception {
        Thread worker = new Thread(() -> {
            long x = 0;
            for (long i = 0; !stopFlag; i++) x += i & 3;
            tight = x > 0 ? 1 : 0;
        });
        worker.start();
        Thread.sleep(20);
        for (int i = 0; i < 5; i++) System.gc();
        stopFlag = true;
        worker.join();
        return tight;
    }

    static double countedWithGc() throws Exception {
        double[] result = new double[1];
        Thread worker = new Thread(() -> {
            double[] data = new double[10_000];
            for (int i = 0; i < data.length; i++) data[i] = i;
            double s = 0;
            for (int r = 0; r < 3000; r++) for (int i = 0; i < data.length; i++) s += data[i] * 0.5;
            result[0] = s;
        });
        worker.start();
        for (int i = 0; i < 10; i++) { System.gc(); Thread.sleep(1); }
        worker.join();
        return result[0];
    }

    public static void main(String[] args) throws Exception {
        for (int i = 0; i < 3; i++) p("local monitor", localMonitor());
        p("reentrant", reentrant(new Object(), 500));
        Box b = new Box();
        Thread setter = new Thread(() -> {
            try { Thread.sleep(30); } catch (InterruptedException e) { return; }
            synchronized (b) { b.v = 99; b.stop = true; }
        });
        setter.start();
        p("plain field under lock", spinPlainUnderLock(b));
        setter.join();
        p("spin with gc", spinVolatileAndGc());
        p("tight loop with gc", tightLoopWithGc());
        p("counted loop with gc", countedWithGc());
        Thread[] ts = new Thread[4];
        for (int t = 0; t < 4; t++) {
            ts[t] = new Thread(() -> {
                for (int i = 0; i < 50_000; i++) {
                    synchronized (LOCK) { counter++; }
                    Object local = new Object();
                    synchronized (local) { local.hashCode(); }
                }
            });
            ts[t].start();
        }
        for (Thread t : ts) t.join();
        p("counter", counter);
    }
}

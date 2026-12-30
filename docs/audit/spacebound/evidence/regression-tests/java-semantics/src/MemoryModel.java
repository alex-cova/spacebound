// run-timeout: 120
// Java memory model guarantees that must hold natively: volatile store-load order
// (Dekker: never both zero), message passing through volatile, VarHandle
// acquire/release, final field publication through a data race, double-checked
// locking and the lazy holder, Thread.start/join edges, thread states while
// blocked and waiting, park/unpark, holdsLock.
import java.lang.invoke.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import java.util.concurrent.locks.*;

public class MemoryModel {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static volatile int x, y;
    static int r1, r2;
    static volatile boolean flag;
    static int data;
    static int plainData;
    static int acqFlag;
    static final VarHandle ACQ;
    static {
        try { ACQ = MethodHandles.lookup().findStaticVarHandle(MemoryModel.class, "acqFlag", int.class); }
        catch (ReflectiveOperationException e) { throw new ExceptionInInitializerError(e); }
    }

    static final class Frozen { final int a, b; final int[] arr; Frozen(int v) { a = v; b = v * 2; arr = new int[]{v, v, v}; } }
    static Frozen shared;

    static final class Lazy { static volatile Lazy instance; final int value; private Lazy() { value = 42; }
        static Lazy get() { Lazy l = instance; if (l == null) { synchronized (Lazy.class) { l = instance; if (l == null) instance = l = new Lazy(); } } return l; } }
    static final class Holder { static final Object H = new int[]{7}; }

    static int dekker(int rounds) throws InterruptedException {
        AtomicInteger phase = new AtomicInteger();
        AtomicInteger done = new AtomicInteger();
        int[] violations = new int[1];
        Thread t1 = new Thread(() -> { for (int i = 1; i <= rounds; i++) { while (phase.get() != i) Thread.onSpinWait(); x = 1; r1 = y; done.incrementAndGet(); } });
        Thread t2 = new Thread(() -> { for (int i = 1; i <= rounds; i++) { while (phase.get() != i) Thread.onSpinWait(); y = 1; r2 = x; done.incrementAndGet(); } });
        t1.start(); t2.start();
        for (int i = 1; i <= rounds; i++) {
            x = 0; y = 0;
            phase.set(i);
            while (done.get() != 2 * i) Thread.onSpinWait();
            if (r1 == 0 && r2 == 0) violations[0]++;
        }
        t1.join(); t2.join();
        return violations[0];
    }

    static int messagePassing(int rounds) throws InterruptedException {
        int bad = 0;
        for (int round = 0; round < rounds; round++) {
            flag = false; data = 0;
            final int v = round + 1;
            Thread w = new Thread(() -> { data = v; flag = true; });
            int[] seen = new int[1];
            Thread r = new Thread(() -> { while (!flag) Thread.onSpinWait(); seen[0] = data; });
            r.start(); w.start(); w.join(); r.join();
            if (seen[0] != v) bad++;
        }
        return bad;
    }

    static int acquireRelease(int rounds) throws InterruptedException {
        int bad = 0;
        AtomicInteger badCount = new AtomicInteger();
        Thread writer = new Thread(() -> { for (int i = 1; i <= rounds; i++) { while ((int) ACQ.getAcquire() != 0) Thread.onSpinWait(); plainData = i; ACQ.setRelease(1); } });
        Thread reader = new Thread(() -> { for (int i = 1; i <= rounds; i++) { while ((int) ACQ.getAcquire() != 1) Thread.onSpinWait(); if (plainData != i) badCount.incrementAndGet(); ACQ.setRelease(0); } });
        writer.start(); reader.start(); writer.join(); reader.join();
        return badCount.get() + bad;
    }

    static int publication(int rounds) throws InterruptedException {
        AtomicInteger bad = new AtomicInteger();
        AtomicBoolean stop = new AtomicBoolean();
        Thread reader = new Thread(() -> {
            while (!stop.get()) {
                Frozen f = shared;
                if (f != null && (f.b != f.a * 2 || f.arr[0] != f.a || f.arr[2] != f.a)) bad.incrementAndGet();
            }
        });
        reader.start();
        for (int i = 1; i <= rounds; i++) shared = new Frozen(i);
        stop.set(true);
        reader.join();
        return bad.get();
    }

    public static void main(String[] args) throws Exception {
        p("dekker violations", dekker(100_000));
        p("volatile message passing bad", messagePassing(300));
        p("acquire/release bad", acquireRelease(100_000));
        p("final field publication bad", publication(1_000_000));

        ExecutorService pool = Executors.newFixedThreadPool(8);
        var futures = new java.util.ArrayList<Future<Integer>>();
        for (int i = 0; i < 64; i++) futures.add(pool.submit(() -> Lazy.get().value + ((int[]) Holder.H)[0]));
        int sum = 0;
        for (var f : futures) sum += f.get();
        pool.shutdown();
        p("double-checked and holder", sum + " " + (Lazy.get() == Lazy.get()));

        int[] plain = new int[1];
        Thread t = new Thread(() -> plain[0] += 1);
        plain[0] = 10;
        t.start();
        t.join();
        p("start/join edge", plain[0]);

        Object lock = new Object();
        Thread blocked = new Thread(() -> { synchronized (lock) { } });
        Thread waiting = new Thread(() -> { synchronized (lock) { try { lock.wait(); } catch (InterruptedException e) { } } });
        Thread timed = new Thread(() -> { try { Thread.sleep(2000); } catch (InterruptedException e) { } });
        Thread parked = new Thread(() -> LockSupport.park());
        waiting.start();
        while (waiting.getState() != Thread.State.WAITING) Thread.sleep(1);
        synchronized (lock) {
            blocked.start();
            while (blocked.getState() != Thread.State.BLOCKED) Thread.sleep(1);
            p("states holding lock", blocked.getState() + " " + waiting.getState() + " " + Thread.holdsLock(lock));
            lock.notifyAll();
        }
        timed.start(); parked.start();
        while (timed.getState() != Thread.State.TIMED_WAITING) Thread.sleep(1);
        while (parked.getState() != Thread.State.WAITING) Thread.sleep(1);
        p("states", timed.getState() + " " + parked.getState() + " " + Thread.holdsLock(lock));
        timed.interrupt();
        LockSupport.unpark(parked);
        blocked.join(); waiting.join(); timed.join(); parked.join(5000);
        p("states after", blocked.getState() + " " + waiting.getState() + " " + timed.getState() + " " + parked.getState());

        LockSupport.unpark(Thread.currentThread());
        LockSupport.park();
        p("park after unpark returns", true);
        Thread.currentThread().interrupt();
        LockSupport.park();
        p("park with interrupt returns, flag kept", Thread.interrupted());

        Thread joinTimeout = new Thread(() -> { try { Thread.sleep(500); } catch (InterruptedException e) { } });
        joinTimeout.start();
        joinTimeout.join(1);
        p("join with timeout", joinTimeout.isAlive());
        joinTimeout.interrupt();
        joinTimeout.join();

        ReentrantReadWriteLock rw = new ReentrantReadWriteLock();
        StampedLock sl = new StampedLock();
        long[] total = new long[2];
        Thread[] rwt = new Thread[4];
        for (int i = 0; i < 4; i++) {
            rwt[i] = new Thread(() -> {
                for (int j = 0; j < 5000; j++) {
                    rw.writeLock().lock();
                    try { total[0]++; } finally { rw.writeLock().unlock(); }
                    long stamp = sl.writeLock();
                    try { total[1]++; } finally { sl.unlockWrite(stamp); }
                }
            });
            rwt[i].start();
        }
        for (Thread th : rwt) th.join();
        p("rw+stamped", total[0] + " " + total[1]);
    }
}

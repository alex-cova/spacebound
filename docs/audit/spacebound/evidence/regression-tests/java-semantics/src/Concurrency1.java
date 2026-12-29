// run-timeout: 120
// Concurrency with deterministic results: synchronized counters across threads,
// synchronized methods (instance and static), volatile flag handoff, AtomicInteger /
// AtomicLong CAS loops, LongAdder, ConcurrentHashMap merge, ThreadLocal values, a
// wait/notify bounded buffer, interrupting a sleeping and a waiting thread, join,
// ExecutorService invokeAll and Future exceptions, CompletableFuture chains, latches,
// barriers, ReentrantLock with conditions, Semaphore, thread names and states.
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import java.util.concurrent.locks.*;

public class Concurrency1 {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static int plainCounter;
    static final Object LOCK = new Object();
    static int staticSyncCounter;
    static synchronized void incStatic() { staticSyncCounter++; }
    int instCounter;
    synchronized void incInst() { instCounter++; }
    static volatile boolean ready;
    static int payload;

    static class Buffer {
        private final int[] items = new int[4];
        private int count, put, take;
        synchronized void put(int v) throws InterruptedException {
            while (count == items.length) wait();
            items[put] = v; put = (put + 1) % items.length; count++;
            notifyAll();
        }
        synchronized int take() throws InterruptedException {
            while (count == 0) wait();
            int v = items[take]; take = (take + 1) % items.length; count--;
            notifyAll();
            return v;
        }
    }

    public static void main(String[] args) throws Exception {
        final int T = 8, N = 20000;
        Thread[] ts = new Thread[T];
        Concurrency1 inst = new Concurrency1();
        for (int i = 0; i < T; i++) {
            ts[i] = new Thread(() -> {
                for (int j = 0; j < N; j++) {
                    synchronized (LOCK) { plainCounter++; }
                    incStatic();
                    inst.incInst();
                }
            }, "counter-" + i);
        }
        for (Thread t : ts) t.start();
        for (Thread t : ts) t.join();
        p("synchronized counters", plainCounter + " " + staticSyncCounter + " " + inst.instCounter);
        p("thread state after join", ts[0].getState() + " " + ts[0].isAlive() + " " + ts[3].getName());

        Thread producer = new Thread(() -> { payload = 42; ready = true; });
        Thread consumer = new Thread(() -> { while (!ready) Thread.onSpinWait(); p("volatile handoff", payload); });
        consumer.start();
        producer.start();
        producer.join();
        consumer.join();

        AtomicInteger ai = new AtomicInteger();
        AtomicLong al = new AtomicLong();
        LongAdder adder = new LongAdder();
        AtomicReference<String> ref = new AtomicReference<>("");
        AtomicIntegerArray aia = new AtomicIntegerArray(4);
        Thread[] cas = new Thread[T];
        for (int i = 0; i < T; i++) {
            final int id = i;
            cas[i] = new Thread(() -> {
                for (int j = 0; j < N; j++) {
                    int cur;
                    do { cur = ai.get(); } while (!ai.compareAndSet(cur, cur + 1));
                    al.addAndGet(2);
                    adder.increment();
                    aia.incrementAndGet(j % 4);
                }
                ref.accumulateAndGet(String.valueOf(id), (a, b) -> a.length() < 3 ? a + b : a);
            });
        }
        for (Thread t : cas) t.start();
        for (Thread t : cas) t.join();
        p("atomics", ai.get() + " " + al.get() + " " + adder.sum() + " " + aia + " " + ref.get().length());
        p("atomic ops", ai.getAndIncrement() + " " + ai.incrementAndGet() + " " + ai.compareAndSet(0, 1) + " " + ai.updateAndGet(x -> x * 2) + " " + al.getAndSet(-1) + " " + al.get());

        ConcurrentHashMap<String, Integer> chm = new ConcurrentHashMap<>();
        ExecutorService pool = Executors.newFixedThreadPool(4);
        List<Callable<Integer>> tasks = new ArrayList<>();
        for (int i = 0; i < 16; i++) {
            final int id = i;
            tasks.add(() -> {
                for (int j = 0; j < 1000; j++) chm.merge("k" + (j % 10), 1, Integer::sum);
                return id * id;
            });
        }
        List<Future<Integer>> results = pool.invokeAll(tasks);
        int sum = 0;
        for (Future<Integer> f : results) sum += f.get();
        p("invokeAll", sum + " " + results.size() + " " + results.get(3).isDone());
        p("ConcurrentHashMap merge", new TreeMap<>(chm));
        Future<?> failing = pool.submit(() -> { throw new IllegalStateException("task failed"); });
        try { failing.get(); } catch (ExecutionException e) { p("ExecutionException", e.getCause() + " | " + e.getMessage()); }
        p("invokeAny", pool.invokeAny(List.of(() -> "only")));
        pool.shutdown();
        p("awaitTermination", pool.awaitTermination(10, TimeUnit.SECONDS) + " " + pool.isShutdown() + " " + pool.isTerminated());
        try { pool.submit(() -> 1); } catch (RejectedExecutionException e) { p("rejected after shutdown", "RejectedExecutionException"); }

        ThreadLocal<String> tl = ThreadLocal.withInitial(() -> "init-" + Thread.currentThread().getName());
        String[] seen = new String[3];
        Thread[] tlThreads = new Thread[3];
        for (int i = 0; i < 3; i++) {
            final int id = i;
            tlThreads[i] = new Thread(() -> {
                String first = tl.get();
                tl.set("set-" + id);
                seen[id] = first + "/" + tl.get();
            }, "tl-" + i);
        }
        for (Thread t : tlThreads) t.start();
        for (Thread t : tlThreads) t.join();
        p("ThreadLocal", Arrays.toString(seen) + " main=" + tl.get());
        tl.remove();
        InheritableThreadLocal<String> itl = new InheritableThreadLocal<>();
        itl.set("from-parent");
        String[] inherited = new String[1];
        Thread child = new Thread(() -> inherited[0] = itl.get());
        child.start();
        child.join();
        p("InheritableThreadLocal", inherited[0]);

        Buffer buf = new Buffer();
        long[] consumed = new long[1];
        Thread prod = new Thread(() -> { try { for (int i = 1; i <= 1000; i++) buf.put(i); buf.put(-1); } catch (InterruptedException e) { } });
        Thread cons = new Thread(() -> { try { int v; while ((v = buf.take()) != -1) consumed[0] += v; } catch (InterruptedException e) { } });
        prod.start(); cons.start(); prod.join(); cons.join();
        p("wait/notify producer-consumer", consumed[0]);

        CountDownLatch sleeping = new CountDownLatch(1);
        String[] interruptResult = new String[1];
        Thread sleeper = new Thread(() -> {
            sleeping.countDown();
            try { Thread.sleep(60000); interruptResult[0] = "slept"; }
            catch (InterruptedException e) { interruptResult[0] = "interrupted, flag now " + Thread.currentThread().isInterrupted(); }
        });
        sleeper.start();
        sleeping.await();
        Thread.sleep(50);
        sleeper.interrupt();
        sleeper.join();
        p("interrupt sleep", interruptResult[0]);
        Object mon = new Object();
        String[] waitResult = new String[1];
        CountDownLatch waiting = new CountDownLatch(1);
        Thread waiter = new Thread(() -> {
            synchronized (mon) {
                waiting.countDown();
                try { mon.wait(); waitResult[0] = "woke"; } catch (InterruptedException e) { waitResult[0] = "wait interrupted"; }
            }
        });
        waiter.start();
        waiting.await();
        synchronized (mon) { waiter.interrupt(); }
        waiter.join();
        p("interrupt wait", waitResult[0]);
        Thread.currentThread().interrupt();
        p("self interrupt", Thread.interrupted() + " " + Thread.interrupted());
        Thread.currentThread().interrupt();
        try { Thread.sleep(10); p("sleep with flag", "no exception"); } catch (InterruptedException e) { p("sleep with flag", "InterruptedException " + Thread.currentThread().isInterrupted()); }
        try { mon.wait(); } catch (IllegalMonitorStateException e) { p("wait without monitor", e.getClass().getSimpleName() + ": " + e.getMessage()); }
        try { mon.notify(); } catch (IllegalMonitorStateException e) { p("notify without monitor", e.getClass().getSimpleName() + ": " + e.getMessage()); }

        CompletableFuture<Integer> cf = CompletableFuture.supplyAsync(() -> 6)
                .thenApply(x -> x * 7)
                .thenCombine(CompletableFuture.completedFuture(100), Integer::sum)
                .thenCompose(x -> CompletableFuture.supplyAsync(() -> x + 1));
        p("CompletableFuture", cf.get(10, TimeUnit.SECONDS));
        CompletableFuture<String> ex = CompletableFuture.<String>supplyAsync(() -> { throw new IllegalArgumentException("cf failed"); })
                .exceptionally(t -> "recovered from " + t.getClass().getSimpleName() + "/" + t.getCause().getMessage());
        p("CF exceptionally", ex.join());
        CompletableFuture<String> handled = CompletableFuture.supplyAsync(() -> "v").thenApply(s -> { if (s.equals("v")) throw new IllegalStateException("boom"); return s; })
                .handle((v, t) -> t == null ? v : "handled " + t.getCause().getMessage());
        p("CF handle", handled.join());
        try { CompletableFuture.supplyAsync(() -> { throw new UnsupportedOperationException("join fail"); }).join(); }
        catch (CompletionException e) { p("CF join exception", e.getCause()); }
        CompletableFuture<Void> all = CompletableFuture.allOf(CompletableFuture.runAsync(() -> { }), CompletableFuture.runAsync(() -> { }));
        all.get(10, TimeUnit.SECONDS);
        p("CF allOf", all.isDone() + " " + all.isCompletedExceptionally());

        CyclicBarrier barrier = new CyclicBarrier(3, () -> p("barrier action", "ran once"));
        AtomicInteger arrived = new AtomicInteger();
        Thread[] bt = new Thread[3];
        for (int i = 0; i < 3; i++) { bt[i] = new Thread(() -> { try { barrier.await(); arrived.incrementAndGet(); } catch (Exception e) { } }); bt[i].start(); }
        for (Thread t : bt) t.join();
        p("barrier", arrived.get());

        ReentrantLock lock = new ReentrantLock();
        Condition notEmpty = lock.newCondition();
        Deque<Integer> q = new ArrayDeque<>();
        int[] got = new int[1];
        Thread lt = new Thread(() -> {
            lock.lock();
            try { while (q.isEmpty()) notEmpty.await(); got[0] = q.poll(); } catch (InterruptedException e) { } finally { lock.unlock(); }
        });
        lt.start();
        lock.lock();
        try { q.add(99); notEmpty.signal(); p("lock reentrancy", lock.isHeldByCurrentThread() + " " + lock.getHoldCount()); } finally { lock.unlock(); }
        lt.join();
        p("condition", got[0]);
        Semaphore sem = new Semaphore(2);
        AtomicInteger maxConcurrent = new AtomicInteger(), current = new AtomicInteger();
        Thread[] st = new Thread[6];
        for (int i = 0; i < st.length; i++) {
            st[i] = new Thread(() -> {
                try {
                    sem.acquire();
                    int c = current.incrementAndGet();
                    maxConcurrent.accumulateAndGet(c, Math::max);
                    Thread.sleep(5);
                    current.decrementAndGet();
                    sem.release();
                } catch (InterruptedException e) { }
            });
            st[i].start();
        }
        for (Thread t : st) t.join();
        p("semaphore bound held", (maxConcurrent.get() <= 2) + " " + sem.availablePermits());
        p("main thread", Thread.currentThread().getName() + " " + Thread.currentThread().isDaemon() + " " + Thread.currentThread().getPriority());
        Thread named = new Thread(() -> { });
        p("default thread name prefix", named.getName().startsWith("Thread-") + " " + named.getState());
        Thread daemon = new Thread(() -> { try { Thread.sleep(100000); } catch (InterruptedException e) { } });
        daemon.setDaemon(true);
        daemon.start();
        p("daemon", daemon.isDaemon() + " " + daemon.isAlive());
        ConcurrentLinkedQueue<Integer> clq = new ConcurrentLinkedQueue<>();
        Thread[] qt = new Thread[4];
        for (int i = 0; i < 4; i++) { final int b = i * 1000; qt[i] = new Thread(() -> { for (int j = 0; j < 1000; j++) clq.add(b + j); }); qt[i].start(); }
        for (Thread t : qt) t.join();
        long qsum = 0;
        for (int v : clq) qsum += v;
        p("ConcurrentLinkedQueue", clq.size() + " " + qsum);
        ForkJoinPool fj = new ForkJoinPool(4);
        p("ForkJoin", fj.submit(() -> java.util.stream.LongStream.rangeClosed(1, 100000).parallel().sum()).get());
        fj.shutdown();
        p("parallel stream", java.util.stream.IntStream.range(0, 10000).parallel().filter(x -> x % 3 == 0).count());
        p("synchronized reentrant", reentrant(5));
    }
    static synchronized int reentrant(int n) { return n == 0 ? 0 : n + reentrant(n - 1); }
}

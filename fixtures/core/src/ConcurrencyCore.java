import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import java.util.concurrent.locks.*;

/** Core concurrency: threads, monitors, locks, executors, futures, atomics, concurrent collections. */
public class ConcurrencyCore {
    static int counter;
    static final Object lock = new Object();
    static boolean ready;
    static int waited;

    static void join(Thread... ts) throws InterruptedException {
        for (Thread t : ts) t.join();
    }

    static void threads() throws Exception {
        Thread t = new Thread(() -> System.out.println("worker:" + Thread.currentThread().getName()));
        t.setName("worker-1");
        System.out.println(t.getName() + " " + t.getState() + " " + t.isAlive() + " " + t.isDaemon());
        t.start();
        join(t);
        System.out.println(t.getState() + " " + t.isAlive() + " " + Thread.currentThread().getName());
        System.out.println(Thread.currentThread() == Thread.currentThread());
        Runnable r = () -> System.out.println("in-place");
        r.run();
        AtomicInteger alive = new AtomicInteger();
        List<Thread> many = new ArrayList<>();
        for (int i = 0; i < 8; i++) {
            Thread w = new Thread(() -> {
                alive.incrementAndGet();
                synchronized (lock) { counter++; }
            });
            many.add(w);
            w.start();
        }
        join(many.toArray(new Thread[0]));
        System.out.println("workers:" + alive.get() + " counter:" + counter);
        counter = 0;
        List<Thread> racers = new ArrayList<>();
        for (int i = 0; i < 8; i++) {
            racers.add(new Thread(() -> {
                for (int k = 0; k < 20000; k++) synchronized (lock) { counter++; }
            }));
            racers.get(i).start();
        }
        join(racers.toArray(new Thread[0]));
        System.out.println("sync:" + counter);
        Thread waiter = new Thread(() -> {
            synchronized (lock) {
                while (!ready) {
                    try { lock.wait(); } catch (InterruptedException e) { return; }
                }
                waited = 1;
            }
        });
        waiter.start();
        Thread.sleep(20);
        synchronized (lock) {
            ready = true;
            lock.notifyAll();
        }
        join(waiter);
        System.out.println("waited:" + waited);
        ThreadLocal<String> local = new ThreadLocal<>();
        InheritableThreadLocal<String> inherited = new InheritableThreadLocal<>();
        local.set("main");
        inherited.set("parent");
        Thread child = new Thread(() -> System.out.println("local:" + local.get() + " inherited:" + inherited.get()));
        child.start();
        join(child);
        System.out.println("main-local:" + local.get());
    }

    static void locks() throws Exception {
        ReentrantLock rl = new ReentrantLock();
        System.out.println(rl.tryLock() + " " + rl.getHoldCount() + " " + rl.isLocked());
        rl.lock();
        System.out.println(rl.getHoldCount() + " " + rl.isHeldByCurrentThread());
        rl.unlock();
        rl.unlock();
        System.out.println(rl.isLocked());
        ReentrantReadWriteLock rw = new ReentrantReadWriteLock();
        rw.readLock().lock();
        System.out.println(rw.getReadLockCount() + " " + rw.isWriteLocked());
        rw.readLock().unlock();
        rw.writeLock().lock();
        System.out.println(rw.isWriteLockedByCurrentThread());
        rw.writeLock().unlock();
        Semaphore sem = new Semaphore(1);
        System.out.println(sem.tryAcquire() + " " + sem.availablePermits() + " " + sem.tryAcquire());
        sem.release();
        System.out.println(sem.availablePermits());
        CountDownLatch start = new CountDownLatch(1), done = new CountDownLatch(3);
        for (int i = 0; i < 3; i++) {
            new Thread(() -> {
                try { start.await(); } catch (InterruptedException e) { return; }
                done.countDown();
            }).start();
        }
        System.out.println(done.getCount());
        start.countDown();
        System.out.println(done.await(5, TimeUnit.SECONDS) + " " + done.getCount());
        CyclicBarrier barrier = new CyclicBarrier(3, () -> System.out.println("barrier-action"));
        AtomicInteger arrived = new AtomicInteger();
        List<Thread> bs = new ArrayList<>();
        for (int i = 0; i < 3; i++) {
            Thread b = new Thread(() -> {
                try { arrived.incrementAndGet(); barrier.await(); } catch (Exception e) { }
            });
            bs.add(b);
            b.start();
        }
        join(bs.toArray(new Thread[0]));
        System.out.println("barrier:" + arrived.get() + " " + barrier.getNumberWaiting());
        StampedLock sl = new StampedLock();
        long stamp = sl.writeLock();
        System.out.println(sl.isWriteLocked() + " " + sl.validate(stamp));
        sl.unlockWrite(stamp);
        Lock support = new ReentrantLock();
        Condition cond = support.newCondition();
        AtomicBoolean signalled = new AtomicBoolean();
        Thread cw = new Thread(() -> {
            support.lock();
            try {
                signalled.set(true);
                cond.await();
            } catch (InterruptedException e) {
            } finally { support.unlock(); }
        });
        cw.start();
        while (!signalled.get()) Thread.yield();
        support.lock();
        cond.signal();
        support.unlock();
        cw.join();
        System.out.println("condition");
        Object monitor = new Object();
        Thread blocked = new Thread(() -> {
            synchronized (monitor) { System.out.println("notified"); }
        });
        synchronized (monitor) {
            blocked.start();
            Thread.sleep(20);
            System.out.println(blocked.getState());
            monitor.notifyAll();
        }
        blocked.join();
    }

    static void executors() throws Exception {
        ExecutorService pool = Executors.newFixedThreadPool(2);
        Future<Integer> f = pool.submit(() -> 21 + 21);
        System.out.println("future:" + f.get() + " " + f.isDone());
        Future<String> callable = pool.submit(() -> "called");
        System.out.println(callable.get(5, TimeUnit.SECONDS));
        List<Future<Integer>> all = pool.invokeAll(List.of(() -> 1, () -> 2, () -> 3));
        int sum = 0;
        for (Future<Integer> x : all) sum += x.get();
        System.out.println("invokeAll:" + sum);
        try {
            pool.submit(() -> { throw new IllegalStateException("task-fail"); }).get();
        } catch (ExecutionException e) {
            System.out.println("exec:" + e.getCause().getMessage());
        }
        pool.shutdown();
        System.out.println(pool.isShutdown() + " " + pool.awaitTermination(5, TimeUnit.SECONDS));
        ExecutorService one = Executors.newSingleThreadExecutor();
        Future<?> noResult = one.submit(() -> System.out.println("runnable-task"));
        noResult.get();
        one.shutdown();
        one.awaitTermination(5, TimeUnit.SECONDS);
        ScheduledExecutorService sched = Executors.newSingleThreadScheduledExecutor();
        AtomicInteger ticks = new AtomicInteger();
        ScheduledFuture<?> tick = sched.scheduleAtFixedRate(() -> {
            if (ticks.incrementAndGet() == 3) { }
        }, 0, 10, TimeUnit.MILLISECONDS);
        Thread.sleep(100);
        tick.cancel(false);
        sched.shutdown();
        sched.awaitTermination(5, TimeUnit.SECONDS);
        System.out.println("scheduled:" + (ticks.get() >= 3));
        CompletableFuture<Integer> cf = CompletableFuture.supplyAsync(() -> 10)
                .thenApply(x -> x * 2)
                .thenCombine(CompletableFuture.completedFuture(5), Integer::sum);
        System.out.println("cf:" + cf.join() + " " + cf.isDone());
        CompletableFuture<Void> both = CompletableFuture.allOf(
                CompletableFuture.runAsync(() -> {}), CompletableFuture.completedFuture(null));
        both.join();
        CompletableFuture<Object> failed = CompletableFuture.supplyAsync(() -> { throw new RuntimeException("boom"); });
        System.out.println(failed.handle((v, e) -> e.getCause().getMessage()).join());
        System.out.println(CompletableFuture.completedFuture("x").thenCompose(s -> CompletableFuture.completedFuture(s + "y")).get());
        ForkJoinPool fj = new ForkJoinPool(2);
        System.out.println("fj:" + fj.submit(() -> 40 + 2).get());
        fj.shutdown();
        fj.awaitTermination(5, TimeUnit.SECONDS);
    }

    static void atomics() throws Exception {
        AtomicInteger ai = new AtomicInteger(1);
        System.out.println(ai.getAndIncrement() + " " + ai.incrementAndGet() + " " + ai.getAndAdd(5)
                + " " + ai.addAndGet(2) + " " + ai.getAndSet(10) + " " + ai.get());
        System.out.println(ai.compareAndSet(10, 20) + " " + ai.compareAndSet(10, 30)
                + " " + ai.getAndUpdate(x -> x + 1) + " " + ai.updateAndGet(x -> x * 2)
                + " " + ai.accumulateAndGet(5, Integer::sum) + " " + ai.getPlain() + " " + ai.getOpaque());
        AtomicLong al = new AtomicLong(7);
        System.out.println(al.getAndIncrement() + " " + al.addAndGet(-2) + " " + al.compareAndSet(6, 9));
        AtomicBoolean ab = new AtomicBoolean(false);
        System.out.println(ab.compareAndSet(false, true) + " " + ab.getAndSet(false) + " " + ab.get());
        AtomicReference<String> ar = new AtomicReference<>("a");
        System.out.println(ar.compareAndSet("a", "b") + " " + ar.getAndUpdate(s -> s + "c") + " " + ar.get());
        Integer[] slot = {1};
        AtomicIntegerArray aia = new AtomicIntegerArray(3);
        aia.set(1, 5);
        System.out.println(aia.getAndIncrement(1) + " " + aia.addAndGet(1, 4) + " " + aia.toString());
        AtomicLongArray ala = new AtomicLongArray(new long[] {1, 2});
        System.out.println(ala.incrementAndGet(0) + " " + ala.get(1));
        AtomicReferenceArray<String> ara = new AtomicReferenceArray<>(new String[] {"x", "y"});
        System.out.println(ara.compareAndSet(0, "x", "X") + " " + ara.getAndSet(1, "Y") + " " + ara.get(0) + ara.get(1));
        LongAdder la = new LongAdder();
        DoubleAdder da = new DoubleAdder();
        AtomicInteger race = new AtomicInteger();
        List<Thread> ts = new ArrayList<>();
        for (int i = 0; i < 4; i++) {
            Thread t = new Thread(() -> {
                for (int k = 0; k < 10000; k++) { la.increment(); da.add(0.5); race.incrementAndGet(); }
            });
            ts.add(t);
            t.start();
        }
        for (Thread t : ts) t.join();
        System.out.println("adders:" + la.sum() + " " + da.sum() + " " + race.get());
        AtomicStampedReference<String> asr = new AtomicStampedReference<>("v", 1);
        System.out.println(asr.compareAndSet("v", "w", 1, 2) + " " + asr.getReference() + " " + asr.getStamp());
        System.out.println(slot[0]);
    }

    static void concurrentCollections() throws Exception {
        ConcurrentHashMap<String, Integer> chm = new ConcurrentHashMap<>();
        chm.put("a", 1);
        chm.putIfAbsent("b", 2);
        chm.computeIfAbsent("c", k -> 3);
        chm.merge("a", 10, Integer::sum);
        chm.compute("b", (k, v) -> v + 5);
        System.out.println(chm.get("a") + " " + chm.get("b") + " " + chm.get("c")
                + " " + chm.containsValue(12) + " " + chm.replace("c", 3, 4) + " " + chm.get("c"));
        System.out.println(chm.remove("b", 7) + " " + chm.size() + " " + new TreeMap<>(chm));
        chm.forEach((k, v) -> {});
        System.out.println(chm.reduce(0L, (k, v) -> v.longValue(), Long::sum));
        ConcurrentHashMap<Integer, Integer> conc = new ConcurrentHashMap<>();
        Thread[] ts = new Thread[4];
        for (int i = 0; i < ts.length; i++) {
            final int id = i;
            ts[i] = new Thread(() -> {
                for (int k = 0; k < 2000; k++) conc.merge(id, 1, Integer::sum);
            });
            ts[i].start();
        }
        for (Thread t : ts) t.join();
        System.out.println("chm-sum:" + conc.values().stream().mapToInt(Integer::intValue).sum());
        ConcurrentLinkedQueue<Integer> clq = new ConcurrentLinkedQueue<>(List.of(1, 2));
        clq.offer(3);
        System.out.println(clq.poll() + " " + clq.peek() + " " + clq.size() + " " + clq);
        ArrayBlockingQueue<Integer> abq = new ArrayBlockingQueue<>(2);
        System.out.println(abq.offer(1) + " " + abq.offer(2) + " " + abq.offer(3)
                + " " + abq.remainingCapacity() + " " + abq.poll() + " " + abq);
        LinkedBlockingQueue<String> lbq = new LinkedBlockingQueue<>();
        lbq.put("a");
        System.out.println(lbq.take() + " " + lbq.isEmpty());
        PriorityBlockingQueue<Integer> pbq = new PriorityBlockingQueue<>(List.of(4, 1, 3));
        System.out.println(pbq.poll() + " " + pbq.poll() + " " + pbq.size());
        CopyOnWriteArrayList<String> cow = new CopyOnWriteArrayList<>(List.of("a", "b"));
        for (String s : cow) { if (s.equals("a")) cow.add("c"); }
        System.out.println(cow + " " + cow.addIfAbsent("b") + " " + cow.indexOf("c"));
        CopyOnWriteArraySet<Integer> cows = new CopyOnWriteArraySet<>(List.of(1, 2, 1));
        System.out.println(cows + " " + cows.size());
        ConcurrentSkipListMap<Integer, String> skip = new ConcurrentSkipListMap<>();
        skip.put(3, "three"); skip.put(1, "one"); skip.put(2, "two");
        System.out.println(skip + " " + skip.firstKey() + " " + skip.floorEntry(2)
                + " " + skip.descendingMap() + " " + skip.pollFirstEntry() + " " + skip);
        ConcurrentSkipListSet<Integer> skips = new ConcurrentSkipListSet<>(Comparator.reverseOrder());
        skips.addAll(List.of(1, 3, 2));
        System.out.println(skips + " " + skips.ceiling(2) + " " + skips.pollLast() + " " + skips);
        ConcurrentLinkedDeque<Integer> deque = new ConcurrentLinkedDeque<>();
        deque.addFirst(2); deque.addLast(1);
        System.out.println(deque + " " + deque.pollFirst() + " " + deque.pollLast());
        ConcurrentHashMap<String, Integer> parallel = new ConcurrentHashMap<>();
        for (int i = 0; i < 20; i++) parallel.put("k" + (i % 10), i);
        System.out.println(parallel.searchValues(1, v -> v == 19 ? "found" : null)
                + " " + (parallel.reduceValues(1, Integer::sum)));
        LinkedTransferQueue<Integer> ltq = new LinkedTransferQueue<>();
        ltq.add(1);
        System.out.println(ltq.poll() + " " + ltq.isEmpty());
        SynchronousQueue<Integer> sync = new SynchronousQueue<>();
        System.out.println(sync.isEmpty() + " " + sync.remainingCapacity());
        DelayQueue<Delayed> dq = new DelayQueue<>();
        System.out.println(dq.size());
    }

    public static void main(String[] args) throws Exception {
        threads();
        locks();
        executors();
        atomics();
        concurrentCollections();
    }
}

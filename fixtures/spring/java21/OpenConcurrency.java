import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import java.util.concurrent.locks.*;

/** Classes of java.util.concurrent that take turns, so that what they print does not depend on timing. */
public class OpenConcurrency {
    record Job(String name, long due) implements Delayed {
        public long getDelay(TimeUnit unit) { return unit.convert(due - System.nanoTime(), TimeUnit.NANOSECONDS); }
        public int compareTo(Delayed other) { return Long.compare(due, ((Job) other).due); }
    }

    public static void main(String[] args) throws Exception {
        Exchanger<String> exchanger = new Exchanger<>();
        String[] got = new String[1];
        Thread other = new Thread(() -> {
            try { got[0] = exchanger.exchange("from the thread"); } catch (InterruptedException e) { got[0] = "interrupted"; }
        });
        other.start();
        System.out.println(exchanger.exchange("from main"));
        other.join();
        System.out.println(got[0]);

        DelayQueue<Job> jobs = new DelayQueue<>();
        long now = System.nanoTime();
        jobs.add(new Job("late", now + 20_000_000));
        jobs.add(new Job("soon", now + 5_000_000));
        System.out.println(jobs.take().name() + " " + jobs.take().name() + " " + jobs.poll());

        BlockingDeque<Integer> deque = new LinkedBlockingDeque<>(3);
        System.out.println(deque.offerFirst(1) + " " + deque.offerLast(2) + " " + deque.offerFirst(0) + " " + deque.offerLast(9));
        System.out.println(deque + " " + deque.takeLast() + " " + deque.takeFirst() + " " + deque.remainingCapacity());

        Semaphore permits = new Semaphore(2, true);
        permits.acquire();
        System.out.println(permits.tryAcquire(2) + " " + permits.tryAcquire() + " " + permits.availablePermits());
        permits.release(3);
        System.out.println(permits.drainPermits() + " " + permits.isFair());

        LongAccumulator largest = new LongAccumulator(Math::max, Long.MIN_VALUE);
        DoubleAdder sum = new DoubleAdder();
        Thread[] threads = new Thread[4];
        for (int t = 0; t < threads.length; t++) {
            int base = t * 1000;
            threads[t] = new Thread(() -> {
                for (int i = 0; i < 1000; i++) { largest.accumulate(base + i); sum.add(0.5); }
            });
            threads[t].start();
        }
        for (Thread thread : threads) thread.join();
        System.out.println(largest + " " + sum.sum());

        AtomicMarkableReference<String> marked = new AtomicMarkableReference<>("a", false);
        System.out.println(marked.compareAndSet("a", "b", false, true) + " " + marked.getReference() + " " + marked.isMarked());
        AtomicStampedReference<String> stamped = new AtomicStampedReference<>("a", 1);
        int[] stamp = new int[1];
        System.out.println(stamped.compareAndSet("a", "b", 2, 3) + " " + stamped.get(stamp) + " " + stamp[0]);

        StampedLock lock = new StampedLock();
        long read = lock.tryOptimisticRead();
        System.out.println(lock.validate(read));
        long write = lock.writeLock();
        System.out.println(lock.validate(read) + " " + lock.isWriteLocked() + " " + (lock.tryReadLock() == 0));
        lock.unlockWrite(write);
        long shared = lock.readLock();
        System.out.println(lock.getReadLockCount() + " " + (lock.tryConvertToWriteLock(shared) != 0) + " " + lock.isWriteLocked());

        Timer timer = new Timer("ticks", true);
        CountDownLatch ticks = new CountDownLatch(3);
        timer.schedule(new TimerTask() { public void run() { ticks.countDown(); if (ticks.getCount() == 0) cancel(); } }, 1, 1);
        System.out.println(ticks.await(5, TimeUnit.SECONDS));
        timer.cancel();
        try { timer.schedule(new TimerTask() { public void run() {} }, 1); } catch (IllegalStateException e) { System.out.println(e.getMessage()); }

        Phaser phaser = new Phaser(1);
        System.out.println(phaser.arrive() + " " + phaser.getPhase() + " " + phaser.register());
        ClassValue<String> names = new ClassValue<>() { protected String computeValue(Class<?> type) { return type.getSimpleName().toLowerCase(); } };
        System.out.println(names.get(String.class) + " " + names.get(OpenConcurrency.class) + " " + (names.get(String.class) == names.get(String.class)));
    }
}

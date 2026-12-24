import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.locks.Lock;
import java.util.concurrent.locks.LockSupport;
import java.util.concurrent.locks.ReentrantLock;

/** Locks and latches, contended and uncontended. */
public class Locks {
    static int counter;

    static void lock() throws InterruptedException {
        ReentrantLock lock = new ReentrantLock();
        Thread[] workers = new Thread[4];
        for (int t = 0; t < workers.length; t++) {
            workers[t] = new Thread(() -> {
                for (int i = 0; i < 5000; i++) {
                    lock.lock();
                    try {
                        counter++;
                    } finally {
                        lock.unlock();
                    }
                }
            });
            workers[t].start();
        }
        for (Thread worker : workers) worker.join();
        System.out.println(counter + " " + lock.isLocked());

        lock.lock();
        lock.lock();
        System.out.println(lock.getHoldCount() + " " + lock.isHeldByCurrentThread());
        Thread other = new Thread(() -> System.out.println("other gets it: " + lock.tryLock()));
        other.start();
        other.join();
        lock.unlock();
        lock.unlock();
        try {
            lock.unlock();
        } catch (IllegalMonitorStateException e) {
            System.out.println("not locked " + e.getMessage());
        }
        Lock fair = new ReentrantLock(true);
        fair.lock();
        fair.unlock();
        System.out.println(fair.tryLock());
    }

    static void latch() throws InterruptedException {
        CountDownLatch latch = new CountDownLatch(3);
        ConcurrentHashMap<String, String> seen = new ConcurrentHashMap<>();
        for (int t = 0; t < 3; t++) {
            String name = "w" + t;
            new Thread(() -> {
                seen.put(name, "done");
                latch.countDown();
            }).start();
        }
        latch.await();
        System.out.println(latch.getCount() + " " + seen);
        CountDownLatch never = new CountDownLatch(1);
        System.out.println(never.await(20, TimeUnit.MILLISECONDS));
        Thread waiter = new Thread(() -> {
            try {
                never.await();
            } catch (InterruptedException e) {
                System.out.println("interrupted " + Thread.currentThread().isInterrupted());
            }
        });
        waiter.start();
        waiter.interrupt();
        waiter.join();
    }

    static void park() throws InterruptedException {
        LockSupport.unpark(Thread.currentThread());
        LockSupport.park();
        System.out.println("had a permit");
        LockSupport.parkNanos(1_000_000L);
        LockSupport.parkUntil(1L);
        System.out.println("timed out");
        Thread parked = new Thread(() -> {
            LockSupport.park("blocker");
            System.out.println("unparked");
        });
        parked.start();
        LockSupport.unpark(parked);
        parked.join();
    }

    public static void main(String[] args) throws InterruptedException {
        lock();
        latch();
        park();
        System.out.println(TimeUnit.SECONDS.toMillis(3) + " " + TimeUnit.MILLISECONDS + " " + TimeUnit.valueOf("DAYS").toHours(2));
        System.out.println(int.class.descriptorString() + String[].class.descriptorString() + Locks.class.descriptorString());
    }
}

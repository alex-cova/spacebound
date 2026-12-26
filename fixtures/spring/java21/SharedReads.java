import java.util.concurrent.CountDownLatch;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.locks.LockSupport;
import java.util.concurrent.locks.ReentrantReadWriteLock;
import java.util.concurrent.locks.StampedLock;

/** Several threads that hold a lock at once, and what a waiting thread waits for. */
public class SharedReads {
    static void readTogether(ReentrantReadWriteLock lock) throws Exception {
        CyclicBarrier inside = new CyclicBarrier(4);
        Thread[] readers = new Thread[4];
        int[] holds = new int[4];
        for (int i = 0; i < readers.length; i++) {
            int number = i;
            readers[i] = new Thread(() -> {
                lock.readLock().lock();
                lock.readLock().lock();
                try {
                    inside.await();
                    holds[number] = lock.getReadHoldCount();
                    inside.await();
                } catch (Exception e) {
                    throw new IllegalStateException(e);
                } finally {
                    lock.readLock().unlock();
                    lock.readLock().unlock();
                }
            });
            readers[i].start();
        }
        for (Thread reader : readers) {
            reader.join();
        }
        System.out.println(holds[0] + holds[1] + holds[2] + holds[3] + " " + lock.getReadLockCount());
    }

    static void waitFor(Object blocker) throws Exception {
        Thread waiting = new Thread(() -> LockSupport.park(blocker));
        waiting.start();
        while (LockSupport.getBlocker(waiting) == null) {
            Thread.onSpinWait();
        }
        System.out.println(LockSupport.getBlocker(waiting));
        LockSupport.unpark(waiting);
        waiting.join();
        System.out.println(LockSupport.getBlocker(waiting));
    }

    public static void main(String[] args) throws Exception {
        readTogether(new ReentrantReadWriteLock());
        readTogether(new ReentrantReadWriteLock(true));
        waitFor("a reason");
        StampedLock stamped = new StampedLock();
        long first = stamped.readLock();
        long second = stamped.readLock();
        CountDownLatch written = new CountDownLatch(1);
        Thread writer = new Thread(() -> {
            long stamp = stamped.writeLock();
            written.countDown();
            stamped.unlockWrite(stamp);
        });
        writer.start();
        System.out.println(stamped.getReadLockCount() + " " + written.getCount());
        stamped.unlockRead(first);
        stamped.unlockRead(second);
        writer.join();
        System.out.println(written.getCount() + " " + stamped.isReadLocked());
    }
}

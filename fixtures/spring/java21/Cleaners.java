import java.lang.ref.Cleaner;
import java.lang.ref.PhantomReference;
import java.lang.ref.ReferenceQueue;
import java.lang.ref.WeakReference;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/** Actions that run once their object is closed or nothing refers to it any more. */
public class Cleaners {
    static final Cleaner CLEANER = Cleaner.create();

    static final class Room implements AutoCloseable {
        private record State(String name, AtomicInteger open, CountDownLatch done) implements Runnable {
            @Override
            public void run() {
                open.decrementAndGet();
                done.countDown();
            }
        }

        private final Cleaner.Cleanable cleanable;

        Room(String name, AtomicInteger open, CountDownLatch done) {
            open.incrementAndGet();
            cleanable = CLEANER.register(this, new State(name, open, done));
        }

        @Override
        public void close() {
            cleanable.clean();
        }
    }

    static void drop(int count, AtomicInteger open, CountDownLatch done) {
        for (int i = 0; i < count; i++) {
            new Room("room " + i, open, done);
        }
    }

    /** Makes others the same way, so that no part of the stack still has an object. */
    static boolean collected(CountDownLatch done) throws InterruptedException {
        for (int i = 0; i < 200; i++) {
            drop(2, new AtomicInteger(), new CountDownLatch(2));
            watch(CLEANER, () -> { });
            System.gc();
            if (done.await(20, TimeUnit.MILLISECONDS)) {
                return true;
            }
        }
        return false;
    }

    /**
     * Runs an action on a stack that is gone afterwards. The next call of this one could have a frame with a place
     * that it never writes, and that would still hold the object.
     */
    static void elsewhere(Runnable action) throws InterruptedException {
        Thread thread = new Thread(action);
        thread.start();
        thread.join();
    }

    static void watch(Cleaner cleaner, Runnable action) {
        cleaner.register(new Object(), action);
    }

    static WeakReference<Object> weak() {
        return new WeakReference<>(new Object());
    }

    static PhantomReference<Object> phantom(ReferenceQueue<Object> queue) {
        return new PhantomReference<>(new Object(), queue);
    }

    public static void main(String[] args) throws Exception {
        AtomicInteger open = new AtomicInteger();
        CountDownLatch closed = new CountDownLatch(1);
        Room first = new Room("first", open, closed);
        try (first) {
            System.out.println("open " + open.get());
        }
        first.close();
        System.out.println("closed " + open.get() + " " + closed.getCount());

        CountDownLatch dropped = new CountDownLatch(20);
        elsewhere(() -> drop(20, open, dropped));
        System.out.println("collected " + collected(dropped) + " open " + open.get());

        CountDownLatch named = new CountDownLatch(1);
        String[] thread = new String[1];
        Cleaner own = Cleaner.create(task -> new Thread(task, "own cleaner"));
        elsewhere(() -> watch(own, () -> {
            thread[0] = Thread.currentThread().getName() + " " + Thread.currentThread().isDaemon();
            named.countDown();
        }));
        System.out.println(collected(named) + " " + thread[0]);

        ReferenceQueue<Object> queue = new ReferenceQueue<>();
        PhantomReference<Object> phantom = phantom(queue);
        WeakReference<Object> weak = weak();
        Object found = null;
        for (int i = 0; i < 200 && found == null; i++) {
            phantom(new ReferenceQueue<>());
            weak();
            System.gc();
            found = queue.remove(20);
        }
        System.out.println((found == phantom) + " " + phantom.get() + " " + weak.get());
        try {
            CLEANER.register(null, () -> { });
        } catch (NullPointerException e) {
            System.out.println("no object: " + e.getMessage());
        }
    }
}

import java.util.concurrent.CountDownLatch;

/** Threads that need a class while another thread still initializes it. */
public class InitRace {
    static class Slow {
        static final int[] VALUES = new int[4];
        static int calls;
        static final String NAME;

        static {
            calls++;
            started.countDown();
            pause();
            for (int i = 0; i < VALUES.length; i++) {
                VALUES[i] = own() + i;
            }
            NAME = "slow";
        }

        // The initializing thread may use the class before it is ready.
        static int own() {
            return calls * 10;
        }
    }

    static class SlowChild extends Slow {
        static final String CHILD = NAME + " child";
    }

    static class Broken {
        static int value = fail();

        static int fail() {
            pause();
            throw new IllegalStateException("broken");
        }
    }

    static final CountDownLatch started = new CountDownLatch(1);

    static void pause() {
        try {
            Thread.sleep(50);
        } catch (InterruptedException e) {
            throw new IllegalStateException(e);
        }
    }

    static int failures;

    static synchronized void failed(Throwable error) {
        failures++;
        if (error instanceof ExceptionInInitializerError) {
            System.out.println("first " + error.getCause());
        }
    }

    public static void main(String[] args) throws InterruptedException {
        String[] seen = new String[6];
        Thread[] threads = new Thread[seen.length];
        for (int t = 0; t < threads.length; t++) {
            int index = t;
            threads[t] = new Thread(() -> {
                String name = index % 2 == 0 ? Slow.NAME : SlowChild.CHILD;
                seen[index] = name + " " + Slow.VALUES[3] + " " + Slow.calls;
            });
            threads[t].start();
        }
        started.await();
        System.out.println(Slow.NAME + " " + Slow.VALUES[0]);
        for (int t = 0; t < threads.length; t++) {
            threads[t].join();
            System.out.println(seen[t]);
        }

        for (int t = 0; t < threads.length; t++) {
            threads[t] = new Thread(() -> {
                try {
                    System.out.println(Broken.value);
                } catch (Throwable e) {
                    failed(e);
                }
            });
            threads[t].start();
        }
        for (Thread thread : threads) {
            thread.join();
        }
        System.out.println(failures + " failed");
    }
}

package feature;

import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;

/** `java.util.concurrent.atomic` compare-and-swap and arithmetic. */
final class AtomicSuite {
    static void run() {
        AtomicInteger ai = new AtomicInteger(1);
        System.out.println("atm:i " + ai.incrementAndGet());
        System.out.println("atm:cas " + (ai.compareAndSet(2, 9) ? ai.get() : -1));
        AtomicLong al = new AtomicLong(10L);
        al.addAndGet(5L);
        System.out.println("atm:l " + al.get());
        AtomicReference<String> ar = new AtomicReference<>("p");
        ar.compareAndSet("p", "q");
        System.out.println("atm:ref " + ar.get().length());
        int[] plain = {0};
        AtomicInteger shared = new AtomicInteger();
        Thread[] pool = new Thread[2];
        for (int i = 0; i < pool.length; i++) {
            final int add = i + 1;
            pool[i] =
                    new Thread(
                            () -> {
                                for (int j = 0; j < add; j++) {
                                    shared.incrementAndGet();
                                }
                            });
            pool[i].start();
        }
        for (Thread t : pool) {
            try {
                t.join();
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
        }
        plain[0] = shared.get();
        System.out.println("atm:thr " + plain[0]);
    }
}
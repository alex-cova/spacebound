import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;

public class AtomicCas {
    public static void main(String[] args) throws Exception {
        AtomicInteger ai = new AtomicInteger(0);
        Thread t1 = new Thread(() -> {
            for (int i = 0; i < 100000; i++) {
                int cur;
                do {
                    cur = ai.get();
                } while (!ai.compareAndSet(cur, cur + 1));
            }
        });
        Thread t2 = new Thread(() -> {
            for (int i = 0; i < 100000; i++) {
                int cur;
                do {
                    cur = ai.get();
                } while (!ai.compareAndSet(cur, cur + 1));
            }
        });
        t1.start();
        t2.start();
        t1.join();
        t2.join();
        System.out.println("ai=" + ai.get());
        AtomicLong al = new AtomicLong(5);
        System.out.println("al=" + al.get() + " class=" + al.getClass().getName());
        AtomicReference<String> ar = new AtomicReference<>("a");
        System.out.println("ar=" + ar.get() + " cas=" + ar.compareAndSet("a", "b") + " now=" + ar.get());
        System.out.println("aiClass=" + ai.getClass().getName());
    }
}

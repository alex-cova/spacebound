import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;

/** The atomic classes, alone and under contention. */
public class Atomics {
    static final AtomicInteger TOTAL = new AtomicInteger();
    static final AtomicLong WIDE = new AtomicLong();
    static final AtomicBoolean LOCKED = new AtomicBoolean();
    static int guarded;

    static class Worker implements Runnable {
        @Override public void run() {
            for (int i = 0; i < 5000; i++) {
                TOTAL.getAndIncrement();
                TOTAL.addAndGet(2);
                TOTAL.decrementAndGet();
                WIDE.getAndAdd(3L);
                while (!LOCKED.compareAndSet(false, true)) {
                    Thread.yield();
                }
                guarded++;
                LOCKED.set(false);
            }
        }
    }

    static class Node extends AtomicReference<String> {
        final int id;

        Node(int id, String value) {
            super(value);
            this.id = id;
        }

        boolean replace(String next) {
            String current = get();
            return compareAndSet(current, current + next + id);
        }
    }

    static class Hits extends AtomicInteger {
        private static final long serialVersionUID = 1L;

        int twice() { return incrementAndGet() + super.addAndGet(1); }

        @Override public String toString() { return "Hits " + get(); }
    }

    static class Switch extends AtomicBoolean {
        private static final long serialVersionUID = 1L;
    }

    static class Sum extends AtomicLong {
        private static final long serialVersionUID = 1L;

        Sum(long start) { super(start); }
    }

    static void subclasses() {
        Node node = new Node(7, "a");
        System.out.println(node.replace("b") + " " + node.get() + " " + node.id + " " + node);
        AtomicReference<String> plain = node;
        plain.set("c");
        System.out.println(node.getAndSet("d") + " " + plain.updateAndGet(s -> s + "e") + " " + plain);
        Hits hits = new Hits();
        System.out.println(hits.twice() + " " + hits + " " + hits.intValue());
        AtomicInteger counter = hits;
        Object object = hits;
        System.out.println(counter + " " + object + " " + counter.toString() + " " + counter.getAndAdd(4));
        Switch flag = new Switch();
        System.out.println(flag.get() + " " + flag.compareAndSet(false, true) + " " + flag);
        Sum sum = new Sum(1L << 33);
        System.out.println(sum.incrementAndGet() + " " + sum.longValue() + " " + sum);
    }

    public static void main(String[] args) throws Exception {
        subclasses();
        AtomicBoolean flag = new AtomicBoolean(true);
        System.out.println(flag.get() + " " + flag + " " + new AtomicBoolean());
        System.out.println(flag.getAndSet(false) + " " + flag.compareAndSet(true, false) + " "
            + flag.compareAndSet(false, true) + " " + flag.get());
        flag.lazySet(false);
        Object object = flag;
        System.out.println(object + " " + object.toString().length() + " " + (object instanceof AtomicBoolean));

        AtomicInteger n = new AtomicInteger(5);
        n.set(7);
        System.out.println(n.getAndSet(9) + " " + n.getAndIncrement() + " " + n.getAndDecrement() + " "
            + n.decrementAndGet() + " " + n.addAndGet(-20) + " " + n.getAndAdd(4) + " " + n.intValue() + " " + n);
        n.lazySet(Integer.MAX_VALUE);
        System.out.println(n.incrementAndGet() + " " + n.addAndGet(-1));

        AtomicLong wide = new AtomicLong();
        wide.set(1L << 40);
        System.out.println(wide.getAndSet(-1) + " " + wide.incrementAndGet() + " " + wide.decrementAndGet() + " "
            + wide.getAndIncrement() + " " + wide.getAndDecrement() + " " + wide.getAndAdd(6) + " " + wide.longValue()
            + " " + wide);

        AtomicReference<String> reference = new AtomicReference<>("a");
        System.out.println(reference.getAndSet("b") + " " + reference.get());
        reference.lazySet("c");
        System.out.println(reference.get());

        Thread[] workers = new Thread[4];
        for (int i = 0; i < workers.length; i++) {
            workers[i] = new Thread(new Worker());
            workers[i].start();
        }
        for (Thread worker : workers) {
            worker.join();
        }
        System.out.println(TOTAL + " " + WIDE + " " + guarded);
    }
}

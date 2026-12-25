import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CountDownLatch;

/** Classes that extend Thread. */
public class ThreadSubclasses {
    static class Counter extends Thread {
        private final int limit;
        private long total;
        private final List<String> seen = new ArrayList<>();
        byte small = 3;

        Counter(String name, int limit) {
            super(name);
            this.limit = limit;
        }

        @Override
        public void run() {
            for (int i = 1; i <= limit; i++) {
                total += i;
                if (i % 1000 == 0) {
                    seen.add(getName() + i);
                }
            }
        }

        long total() {
            return total;
        }
    }

    /** Inherits run, so it runs what it was given. */
    static class Wrapper extends Thread {
        final String label = "wrapped";

        Wrapper(Runnable task) {
            super(task);
        }

        Wrapper(Runnable task, String name) {
            super(task, name);
        }
    }

    static class Before extends Wrapper {
        Before(Runnable task) {
            super(task, "before");
        }

        @Override
        public void run() {
            System.out.println("before " + label);
            super.run();
            System.out.println("after");
        }
    }

    static class Overridden extends Thread {
        @Override
        public void start() {
            System.out.println("starting");
            super.start();
        }

        @Override
        public void interrupt() {
            System.out.println("interrupting");
            super.interrupt();
        }

        @Override
        public void run() {
            try {
                Thread.sleep(60_000);
                System.out.println("slept");
            } catch (InterruptedException e) {
                System.out.println("interrupted " + isInterrupted());
            }
        }

        @Override
        public String toString() {
            return "my thread";
        }
    }

    static class Failing extends Thread {
        Failing() {
            super("failing");
        }

        @Override
        public void run() {
            throw new IllegalStateException("from " + Thread.currentThread().getName());
        }
    }

    public static void main(String[] args) throws Exception {
        Counter counter = new Counter("count", 5000);
        System.out.println(counter.getState() + " " + counter.isAlive() + " " + counter.getName() + " " + counter.total());
        counter.start();
        counter.join();
        System.out.println(counter.getState() + " " + counter.isAlive() + " " + counter.total() + " " + counter.seen + " "
            + counter.small);

        Thread wrapper = new Wrapper(() -> System.out.println("task on " + Thread.currentThread().getName()), "wrapper");
        wrapper.start();
        wrapper.join();
        Thread before = new Before(() -> System.out.println("task " + (Thread.currentThread() instanceof Before)));
        before.start();
        before.join();
        before.run();
        new Wrapper(null).run();

        Thread overridden = new Overridden();
        overridden.start();
        overridden.interrupt();
        overridden.join();
        System.out.println(overridden + " " + overridden.getClass().getSimpleName() + " "
            + overridden.getClass().getSuperclass());

        Thread failing = new Failing();
        failing.start();
        failing.join();

        CountDownLatch latch = new CountDownLatch(3);
        Thread[] many = new Thread[3];
        for (int i = 0; i < many.length; i++) {
            int number = i;
            many[i] = new Thread("local" + i) {
                @Override
                public void run() {
                    synchronized (latch) {
                        latch.countDown();
                    }
                    if (number == 2) {
                        System.out.println("anonymous " + getName());
                    }
                }
            };
        }
        for (Thread thread : many) {
            thread.start();
        }
        latch.await();
        for (Thread thread : many) {
            thread.join();
        }
        System.out.println(latch.getCount() + " " + (many[0].getId() != many[1].getId()));

        ThreadLocal<String> local = ThreadLocal.withInitial(() -> "first");
        local.set("main");
        Thread reader = new Thread() {
            @Override
            public void run() {
                System.out.println(local.get());
                local.set("reader");
                System.out.println(local.get());
            }
        };
        reader.start();
        reader.join();
        System.out.println(local.get());
        long sum = 0;
        for (int round = 0; round < 200; round++) {
            Counter each = new Counter("each", 10);
            each.start();
            each.join();
            sum += each.total();
        }
        System.out.println(sum);
    }
}

/** Collections while threads run, block, start, and finish. */
public class GcThreads {
    static final Object lock = new Object();
    static final Object gate = new Object();
    static volatile boolean stop;
    static volatile int ready;
    static int shared;
    static int spinTotal;

    static class Node {
        Node next;
        int value;
        Node(int value, Node next) {
            this.value = value;
            this.next = next;
        }
    }

    /** Builds and checks lists while other threads force collections. */
    static class Builder implements Runnable {
        final int seed;
        boolean ok = true;
        Builder(int seed) {
            this.seed = seed;
        }
        public void run() {
            for (int round = 0; round < 60; round++) {
                Node head = null;
                for (int i = 0; i < 200; i++) {
                    head = new Node(seed + i, head);
                }
                int i = 199;
                for (Node n = head; n != null; n = n.next) {
                    ok &= n.value == seed + i--;
                }
                ok &= ("s" + seed + round).length() > 2;
                synchronized (lock) {
                    shared++;
                }
            }
        }
    }

    /** A loop with no calls and no allocation still has to stop. */
    static class Spinner implements Runnable {
        public void run() {
            int n = 0;
            ready++;
            while (!stop) {
                n++;
            }
            spinTotal = n;
        }
    }

    static class Waiter implements Runnable {
        String result = "none";
        public void run() {
            String mine = "wait" + shared;
            synchronized (gate) {
                ready++;
                try {
                    gate.wait();
                    result = "notified " + mine.startsWith("wait");
                } catch (InterruptedException e) {
                    result = "interrupted " + mine.startsWith("wait");
                }
            }
        }
    }

    static class Sleeper implements Runnable {
        String result = "none";
        public void run() {
            String mine = "sleep" + shared;
            try {
                Thread.sleep(60000L);
            } catch (InterruptedException e) {
                result = "woken " + mine.startsWith("sleep");
            }
        }
    }

    /** Holds a monitor while another thread interrupts it. */
    static class Holder implements Runnable {
        String result = "none";
        public void run() {
            synchronized (lock) {
                ready++;
                while (!Thread.currentThread().isInterrupted()) {
                    Thread.onSpinWait();
                }
                result = "left block";
            }
        }
    }

    static void awaitReady(int n) throws InterruptedException {
        while (ready < n) {
            Thread.sleep(1L);
        }
    }

    public static void main(String[] args) throws InterruptedException {
        Thread spin = new Thread(new Spinner());
        spin.start();
        awaitReady(1);
        for (int i = 0; i < 20; i++) {
            System.gc();
        }
        stop = true;
        spin.join();
        System.out.println("spinner stopped " + (spinTotal != 0));

        Builder[] builders = new Builder[4];
        Thread[] threads = new Thread[4];
        for (int i = 0; i < 4; i++) {
            builders[i] = new Builder(i * 1000);
            threads[i] = new Thread(builders[i], "b" + i);
            threads[i].start();
        }
        for (int i = 0; i < 20; i++) {
            System.gc();
        }
        boolean ok = true;
        for (int i = 0; i < 4; i++) {
            threads[i].join();
            ok &= builders[i].ok;
        }
        System.out.println("builders " + ok + " " + shared);

        ready = 0;
        Waiter first = new Waiter();
        Waiter second = new Waiter();
        Sleeper sleeper = new Sleeper();
        Thread w1 = new Thread(first);
        w1.start();
        awaitReady(1);
        Thread w2 = new Thread(second);
        w2.start();
        awaitReady(2);
        Thread s = new Thread(sleeper);
        s.start();
        System.gc();
        w2.interrupt();
        w2.join();
        System.gc();
        synchronized (gate) {
            gate.notify();
        }
        w1.join();
        s.interrupt();
        s.join();
        System.out.println(first.result + ", " + second.result + ", " + sleeper.result);

        ready = 0;
        Holder holder = new Holder();
        Thread h = new Thread(holder);
        h.start();
        awaitReady(1);
        h.interrupt();
        synchronized (lock) {
            System.out.println("holder " + holder.result);
        }
        h.join();

        // Never joined: the collector reaps thread objects and their stacks.
        for (int i = 0; i < 100; i++) {
            Thread t = new Thread(new Builder(i));
            t.start();
            if (i % 10 == 0) {
                System.gc();
            }
            if (i % 5 == 0) {
                t.join();
            }
        }
        System.out.println("done");
    }
}

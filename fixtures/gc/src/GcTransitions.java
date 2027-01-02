// Threads that keep entering and leaving blocking calls while others make the
// collector run: sockets, monitors, park and unpark, interrupts, sleep, join,
// and threads that start and end, over a heap that stays large. Everything a
// thread holds across a blocking call is checked afterwards, and so is what
// one thread hands to another. A watchdog ends a run that hangs.
// `check-gc.sh` runs it with and without SPACEBOUND_GC_FAST_SAFE.
// With GC_TRANSITIONS_SMALL set it does much less, for stress mode, which
// collects so often that the full size takes many minutes. The output is the
// same either way.
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.ArrayDeque;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.locks.LockSupport;

public class GcTransitions {
    static final class Node {
        final Node next;
        final long value;
        final byte[] payload;

        Node(Node next, long value, int size) {
            this.next = next;
            this.value = value;
            this.payload = new byte[size];
            java.util.Arrays.fill(payload, (byte) value);
        }
    }

    static Node list(long seed, int length) {
        Node head = null;
        for (int i = 0; i < length; i++) head = new Node(head, seed + i, (int) ((seed + i) % 120));
        return head;
    }

    static void verify(Node head, long seed, int length, String where) {
        int i = length;
        for (Node n = head; n != null; n = n.next) {
            i--;
            if (n.value != seed + i) throw new AssertionError(where + ": value at " + i);
            for (byte b : n.payload) {
                if (b != (byte) n.value) throw new AssertionError(where + ": payload at " + i);
            }
        }
        if (i != 0) throw new AssertionError(where + ": " + i + " nodes lost");
    }

    static final AtomicLong checks = new AtomicLong();

    static final boolean SMALL = System.getenv("GC_TRANSITIONS_SMALL") != null;

    static int scaled(int full) {
        return SMALL ? Math.max(1, full / 20) : full;
    }

    // Pairs of threads that talk over a socket, each holding a list across
    // every blocking read and write.
    static void sockets(int pairs, int messages) throws Exception {
        try (ServerSocket server = new ServerSocket(0, 64, InetAddress.getLoopbackAddress())) {
            Thread[] threads = new Thread[pairs * 2];
            for (int p = 0; p < pairs; p++) {
                threads[2 * p] = new Thread(() -> {
                    try (Socket s = server.accept()) {
                        DataInputStream in = new DataInputStream(s.getInputStream());
                        DataOutputStream out = new DataOutputStream(s.getOutputStream());
                        for (int i = 0; i < messages; i++) {
                            Node held = list(i, 20);
                            long value = in.readLong();
                            out.writeLong(value + 1);
                            out.flush();
                            verify(held, i, 20, "server");
                            checks.incrementAndGet();
                        }
                    } catch (Exception e) {
                        throw new AssertionError(e);
                    }
                });
                int id = p;
                threads[2 * p + 1] = new Thread(() -> {
                    try (Socket s = new Socket(InetAddress.getLoopbackAddress(), server.getLocalPort())) {
                        DataInputStream in = new DataInputStream(s.getInputStream());
                        DataOutputStream out = new DataOutputStream(s.getOutputStream());
                        for (int i = 0; i < messages; i++) {
                            Node held = list(1000L * id + i, 20);
                            out.writeLong(i);
                            out.flush();
                            if (in.readLong() != i + 1) throw new AssertionError("reply");
                            verify(held, 1000L * id + i, 20, "client");
                            checks.incrementAndGet();
                        }
                    } catch (Exception e) {
                        throw new AssertionError(e);
                    }
                });
            }
            for (Thread t : threads) t.start();
            for (Thread t : threads) t.join();
        }
    }

    // A queue with wait and notify: lists go from producers to consumers.
    static void monitors(int items) throws Exception {
        ArrayDeque<Node> queue = new ArrayDeque<>();
        AtomicLong taken = new AtomicLong();
        Thread[] threads = new Thread[6];
        for (int p = 0; p < 3; p++) {
            threads[p] = new Thread(() -> {
                for (int i = 0; i < items; i++) {
                    Node made = list(i * 100L, 10);
                    synchronized (queue) {
                        while (queue.size() >= 4) await(queue);
                        queue.add(made);
                        queue.notifyAll();
                    }
                }
            });
            threads[p + 3] = new Thread(() -> {
                for (int i = 0; i < items; i++) {
                    Node got;
                    synchronized (queue) {
                        while (queue.isEmpty()) await(queue);
                        got = queue.remove();
                        queue.notifyAll();
                    }
                    long last = got.value;
                    verify(got, last - 9, 10, "consumer");
                    taken.incrementAndGet();
                }
            });
        }
        for (Thread t : threads) t.start();
        for (Thread t : threads) t.join();
        if (taken.get() != 3L * items) throw new AssertionError("taken " + taken.get());
        checks.addAndGet(taken.get());
    }

    static void await(Object lock) {
        try {
            lock.wait();
        } catch (InterruptedException e) {
            throw new AssertionError(e);
        }
    }

    // A token passed around a ring with park and unpark.
    static volatile int turn;
    static volatile Node token;

    static void parking(int threads, int rounds) throws Exception {
        Thread[] ring = new Thread[threads];
        turn = 0;
        token = list(0, 10);
        for (int t = 0; t < threads; t++) {
            int id = t;
            ring[t] = new Thread(() -> {
                for (int r = 0; r < rounds; r++) {
                    int mine = r * threads + id;
                    while (turn != mine) {
                        if ((r & 7) == 0) LockSupport.parkNanos(50_000);
                        else LockSupport.park();
                    }
                    verify(token, mine, 10, "ring");
                    token = list(mine + 1, 10);
                    turn = mine + 1;
                    if (mine + 1 < rounds * threads) LockSupport.unpark(ring[(id + 1) % threads]);
                    checks.incrementAndGet();
                }
            });
        }
        for (Thread t : ring) t.start();
        for (Thread t : ring) t.join();
    }

    // Threads interrupted in sleep, wait and join, many of them short-lived.
    static void interrupts(int rounds) throws Exception {
        Object lock = new Object();
        for (int r = 0; r < rounds; r++) {
            int kind = r % 3;
            long seed = r;
            Thread main = Thread.currentThread();
            Thread sleeper = new Thread(() -> {
                Node held = list(seed, 15);
                try {
                    if (kind == 0) Thread.sleep(60_000);
                    else if (kind == 1) {
                        synchronized (lock) {
                            lock.wait();
                        }
                    } else new Semaphore().acquire();
                    throw new AssertionError("woke by itself");
                } catch (InterruptedException e) {
                    verify(held, seed, 15, "interrupted");
                    checks.incrementAndGet();
                }
            });
            sleeper.start();
            if ((r & 1) == 0) Thread.yield();
            sleeper.interrupt();
            sleeper.join();
        }
    }

    static final class Semaphore {
        private final java.util.concurrent.Semaphore none = new java.util.concurrent.Semaphore(0);

        void acquire() throws InterruptedException {
            none.acquire();
        }
    }

    public static void main(String[] args) throws Exception {
        Thread watchdog = new Thread(() -> {
            try {
                Thread.sleep(240_000);
            } catch (InterruptedException e) {
                return;
            }
            System.out.println("watchdog: hung");
            Runtime.getRuntime().halt(99);
        });
        watchdog.setDaemon(true);
        watchdog.start();

        Node[] live = new Node[64];
        int kept = scaled(1500);
        for (int i = 0; i < live.length; i++) live[i] = list(i * 10_000L, kept);

        stop = false;
        Thread collector = new Thread(() -> {
            while (!stop) {
                System.gc();
                try {
                    Thread.sleep(20);
                } catch (InterruptedException e) {
                    return;
                }
            }
        });
        collector.start();

        for (int round = 0; round < 3; round++) {
            sockets(6, scaled(2000));
            monitors(scaled(2000));
            parking(4, scaled(1000));
            interrupts(scaled(300));
            for (int i = round; i < live.length; i += 3) {
                verify(live[i], i * 10_000L, kept, "live heap");
                live[i] = list(i * 10_000L, kept);
            }
            long expected = (round + 1) * (2L * 6 * scaled(2000) + 3L * scaled(2000) + 4L * scaled(1000) + scaled(300));
            if (checks.get() != expected) throw new AssertionError("checks " + checks.get() + " of " + expected);
            System.out.println("round " + round + " done");
        }
        stop = true;
        collector.join();
        for (int i = 0; i < live.length; i++) verify(live[i], i * 10_000L, kept, "live heap at the end");
        System.out.println("done");
        watchdog.interrupt();
    }

    static volatile boolean stop;
}

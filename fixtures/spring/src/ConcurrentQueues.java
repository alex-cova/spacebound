import java.util.ArrayList;
import java.util.Deque;
import java.util.Iterator;
import java.util.List;
import java.util.NoSuchElementException;
import java.util.Queue;
import java.util.concurrent.ConcurrentLinkedDeque;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicIntegerArray;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicLongArray;
import java.util.concurrent.atomic.AtomicReference;
import java.util.concurrent.atomic.AtomicReferenceArray;

/** Queues without locks and arrays of atomic values, alone and between threads. */
public class ConcurrentQueues {
    public static void main(String[] args) throws Exception {
        queues();
        deques();
        arrays();
        references();
        threads();
    }

    private static void queues() {
        Queue<String> queue = new ConcurrentLinkedQueue<>(List.of("a", "b"));
        queue.add("c");
        queue.offer("d");
        System.out.println(queue + " " + queue.size() + " " + queue.peek() + " " + queue.contains("c"));
        System.out.println(queue.remove("b") + " " + queue.remove("x") + " " + queue.poll() + " " + queue);
        for (Iterator<String> i = queue.iterator(); i.hasNext(); ) {
            if (i.next().equals("c")) {
                i.remove();
            }
        }
        System.out.println(queue + " " + queue.isEmpty() + " " + queue.poll() + " " + queue.poll());
        try {
            queue.add(null);
        } catch (NullPointerException e) {
            System.out.println("no null");
        }
    }

    private static void deques() {
        Deque<String> deque = new ConcurrentLinkedDeque<>();
        deque.addFirst("b");
        deque.addLast("c");
        deque.push("a");
        System.out.println(deque + " " + deque.getFirst() + " " + deque.getLast() + " " + deque.size());
        System.out.println(deque.removeLast() + " " + deque.pollFirst() + " " + deque.removeFirstOccurrence("b"));
        try {
            deque.removeFirst();
        } catch (NoSuchElementException e) {
            System.out.println("empty " + e.getMessage());
        }
        deque.addAll(List.of("x", "y", "z"));
        StringBuilder backwards = new StringBuilder();
        deque.descendingIterator().forEachRemaining(backwards::append);
        System.out.println(backwards);
        deque.removeIf(s -> s.equals("y"));
        System.out.println(deque);
    }

    private static void arrays() {
        AtomicLongArray longs = new AtomicLongArray(3);
        longs.set(0, 5);
        longs.lazySet(1, 7);
        System.out.println(
                longs.incrementAndGet(0) + " " + longs.getAndAdd(1, 10) + " " + longs.addAndGet(2, 1L << 40));
        System.out.println(longs.compareAndSet(0, 6, 60) + " " + longs.compareAndSet(0, 6, 61) + " " + longs);
        System.out.println(longs.updateAndGet(1, v -> v * 2) + " " + longs.getAndSet(1, -1) + " " + longs.get(1));
        System.out.println(longs.compareAndExchange(1, -1, 3) + " " + longs.compareAndExchange(1, -1, 4));
        try {
            longs.get(3);
        } catch (IndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }
        AtomicIntegerArray ints = new AtomicIntegerArray(new int[] {1, 2, 3});
        System.out.println(ints.getAndIncrement(0) + " " + ints.accumulateAndGet(2, 4, Math::max) + " " + ints);
        AtomicReferenceArray<String> names = new AtomicReferenceArray<>(2);
        System.out.println(names.getAndSet(0, "one") + " " + names.compareAndSet(0, "one", "two") + " " + names);
    }

    private static void references() {
        AtomicReference<String> name = new AtomicReference<>("a");
        System.out.println(name.getAndUpdate(s -> s + "b") + " " + name.updateAndGet(s -> s + "c"));
        System.out.println(name.accumulateAndGet("d", String::concat) + " " + name.getAndAccumulate("e", String::concat));
        System.out.println(name.getPlain() + " " + name);
        AtomicLong number = new AtomicLong(5);
        System.out.println(number.updateAndGet(n -> n * 3) + " " + number.accumulateAndGet(4, Math::min) + " "
                + number.getAndAccumulate(6, Long::sum) + " " + number.weakCompareAndSetPlain(10, 11) + " "
                + number.compareAndExchange(11, 12) + " " + number.getAcquire());
        AtomicInteger count = new AtomicInteger(5);
        System.out.println(count.updateAndGet(n -> n * 3) + " " + count.accumulateAndGet(4, Math::min) + " "
                + count.getAndUpdate(n -> -n) + " " + count.compareAndExchange(-4, 12) + " " + count.getPlain());
        AtomicBoolean flag = new AtomicBoolean();
        System.out.println(flag.compareAndExchange(false, true) + " " + flag.getAcquire() + " "
                + flag.weakCompareAndSetPlain(true, false) + " " + flag.getPlain());
    }

    private static void threads() throws Exception {
        ConcurrentLinkedQueue<Integer> queue = new ConcurrentLinkedQueue<>();
        ConcurrentLinkedDeque<Integer> deque = new ConcurrentLinkedDeque<>();
        AtomicLongArray sums = new AtomicLongArray(2);
        AtomicLong taken = new AtomicLong();
        List<Thread> threads = new ArrayList<>();
        for (int t = 0; t < 4; t++) {
            int base = t * 1000;
            threads.add(new Thread(() -> {
                for (int i = 1; i <= 1000; i++) {
                    queue.add(base + i);
                    if (i % 2 == 0) {
                        deque.addFirst(base + i);
                    } else {
                        deque.addLast(base + i);
                    }
                }
            }));
            threads.add(new Thread(() -> {
                while (taken.get() < 8000) {
                    Integer first = queue.poll();
                    if (first != null) {
                        sums.addAndGet(0, first);
                        taken.incrementAndGet();
                    }
                    Integer second = first == null ? deque.pollLast() : deque.pollFirst();
                    if (second != null) {
                        sums.addAndGet(1, second);
                        taken.incrementAndGet();
                    }
                }
            }));
        }
        for (Thread thread : threads) {
            thread.start();
        }
        for (Thread thread : threads) {
            thread.join();
        }
        System.out.println(sums + " " + queue.size() + " " + deque.size());
    }
}

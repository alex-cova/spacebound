import java.util.concurrent.BrokenBarrierException;
import java.util.concurrent.CancellationException;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.locks.Condition;
import java.util.concurrent.locks.ReentrantLock;

/** Futures, barriers, conditions and what a thread waits for. */
public class Futures {
    public static void main(String[] args) throws Exception {
        completed();
        async();
        failures();
        tasks();
        barriers();
        conditions();
        states();
    }

    private static void completed() throws Exception {
        CompletableFuture<String> future = new CompletableFuture<>();
        CompletableFuture<Integer> length = future.thenApply(String::length).whenComplete(
                (n, e) -> System.out.println("length " + n + " " + e));
        System.out.println(future.isDone() + " " + future.getNow("none") + " " + future.getNumberOfDependents());
        System.out.println(future.complete("word") + " " + future.complete("other") + " " + future.get());
        System.out.println(length.join() + " " + length.isCompletedExceptionally());
        CompletableFuture<Integer> both = length.thenCombine(CompletableFuture.completedFuture(3), Integer::sum);
        System.out.println(both.get(1, TimeUnit.SECONDS) + " " + both.thenCompose(
                n -> CompletableFuture.completedFuture(n * 2)).join());
    }

    private static void async() throws Exception {
        CountDownLatch gate = new CountDownLatch(1);
        CompletableFuture<Integer> slow = CompletableFuture.supplyAsync(() -> {
            try {
                gate.await();
            } catch (InterruptedException e) {
                return -1;
            }
            return 20;
        });
        CompletableFuture<Void> run = CompletableFuture.runAsync(() -> {}, Runnable::run);
        CompletableFuture<Void> all = CompletableFuture.allOf(slow, run);
        System.out.println(all.isDone());
        try {
            slow.get(5, TimeUnit.MILLISECONDS);
        } catch (TimeoutException e) {
            System.out.println("timed out");
        }
        gate.countDown();
        all.join();
        System.out.println(slow.join() + " " + slow.thenApplyAsync(n -> n + 1).get());
        System.out.println(CompletableFuture.anyOf(slow, new CompletableFuture<>()).join());
    }

    private static void failures() throws Exception {
        CompletableFuture<String> failed = CompletableFuture.supplyAsync(() -> {
            throw new IllegalStateException("broken");
        });
        try {
            failed.join();
        } catch (CompletionException e) {
            System.out.println(e.getMessage() + " / " + e.getCause());
        }
        try {
            failed.get();
        } catch (ExecutionException e) {
            System.out.println(e.getCause());
        }
        System.out.println(failed.exceptionally(e -> "saved " + e.getClass().getSimpleName()).join());
        System.out.println(failed.handle((v, e) -> v + " " + (e != null)).get());
        CompletableFuture<String> cancelled = new CompletableFuture<>();
        System.out.println(cancelled.cancel(true) + " " + cancelled.isCancelled());
        try {
            cancelled.join();
        } catch (CancellationException e) {
            System.out.println("cancelled");
        }
        System.out.println(CompletableFuture.failedFuture(new RuntimeException("x")).isCompletedExceptionally());
    }

    private static void tasks() throws Exception {
        FutureTask<Integer> task = new FutureTask<>(() -> 6 * 7);
        System.out.println(task.isDone());
        new Thread(task).start();
        System.out.println(task.get() + " " + task.isDone() + " " + task.cancel(true));
        FutureTask<Integer> failing = new FutureTask<>(() -> {
            throw new java.io.IOException("no");
        });
        failing.run();
        try {
            failing.get();
        } catch (ExecutionException e) {
            System.out.println(e.getMessage());
        }
        FutureTask<String> cancelled = new FutureTask<>(() -> {}, "never");
        System.out.println(cancelled.cancel(false) + " " + cancelled.isCancelled());
    }

    private static void barriers() throws Exception {
        AtomicInteger rounds = new AtomicInteger();
        CyclicBarrier barrier = new CyclicBarrier(3, rounds::incrementAndGet);
        Thread[] threads = new Thread[2];
        for (int t = 0; t < threads.length; t++) {
            threads[t] = new Thread(() -> {
                try {
                    for (int i = 0; i < 10; i++) {
                        barrier.await();
                    }
                } catch (InterruptedException | BrokenBarrierException e) {
                    System.out.println("unexpected " + e);
                }
            });
            threads[t].start();
        }
        for (int i = 0; i < 10; i++) {
            barrier.await();
        }
        for (Thread thread : threads) {
            thread.join();
        }
        System.out.println(rounds + " " + barrier.getParties() + " " + barrier.isBroken());
        try {
            barrier.await(2, TimeUnit.MILLISECONDS);
        } catch (TimeoutException e) {
            System.out.println("barrier timed out, broken " + barrier.isBroken());
        }
    }

    private static void conditions() throws Exception {
        ReentrantLock lock = new ReentrantLock();
        Condition full = lock.newCondition();
        int[] value = {0};
        Thread writer = new Thread(() -> {
            lock.lock();
            try {
                value[0] = 9;
                full.signalAll();
            } finally {
                lock.unlock();
            }
        });
        lock.lock();
        try {
            writer.start();
            while (value[0] == 0) {
                full.await();
            }
            System.out.println("read " + value[0] + " " + full.await(1, TimeUnit.MILLISECONDS));
        } finally {
            lock.unlock();
        }
        writer.join();
    }

    private static void states() throws Exception {
        Object monitor = new Object();
        CountDownLatch gate = new CountDownLatch(1);
        Thread waiting = new Thread(() -> {
            try {
                gate.await();
            } catch (InterruptedException e) {
                System.out.println("interrupted");
            }
        });
        Thread sleeping = new Thread(() -> {
            try {
                Thread.sleep(60_000);
            } catch (InterruptedException e) {
                System.out.println("woken");
            }
        });
        Thread blocked = new Thread(() -> {
            synchronized (monitor) {
                System.out.println("entered");
            }
        });
        System.out.println(waiting.getState() + " " + Thread.currentThread().getState());
        waiting.start();
        await(waiting, Thread.State.WAITING);
        sleeping.start();
        await(sleeping, Thread.State.TIMED_WAITING);
        synchronized (monitor) {
            blocked.start();
            await(blocked, Thread.State.BLOCKED);
        }
        blocked.join();
        gate.countDown();
        waiting.join();
        sleeping.interrupt();
        sleeping.join();
        System.out.println(waiting.getState() + " " + (blocked.getState() == Thread.State.TERMINATED));
    }

    private static void await(Thread thread, Thread.State state) throws InterruptedException {
        while (thread.getState() != state) {
            Thread.sleep(1);
        }
        System.out.println(state);
    }
}

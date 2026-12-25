import java.util.ArrayList;
import java.util.ConcurrentModificationException;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.CountedCompleter;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.ForkJoinPool;
import java.util.concurrent.ForkJoinTask;
import java.util.concurrent.ForkJoinWorkerThread;
import java.util.concurrent.Future;
import java.util.concurrent.RecursiveAction;
import java.util.concurrent.RecursiveTask;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

/** ForkJoinPool, its tasks and the common pool. */
public class ForkJoin {
    static class Fibonacci extends RecursiveTask<Integer> {
        final int n;

        Fibonacci(int n) {
            this.n = n;
        }

        @Override
        protected Integer compute() {
            if (n < 2) {
                return n;
            }
            Fibonacci first = new Fibonacci(n - 1);
            first.fork();
            return new Fibonacci(n - 2).compute() + first.join();
        }
    }

    static class Increment extends RecursiveAction {
        final long[] values;
        final int from;
        final int to;

        Increment(long[] values, int from, int to) {
            this.values = values;
            this.from = from;
            this.to = to;
        }

        @Override
        protected void compute() {
            if (to - from < 100) {
                for (int i = from; i < to; i++) {
                    values[i]++;
                }
                return;
            }
            int middle = (from + to) >>> 1;
            invokeAll(new Increment(values, from, middle), new Increment(values, middle, to));
        }
    }

    static class Search extends CountedCompleter<Void> {
        final int[] values;
        final int from;
        final int to;
        final AtomicInteger found;

        Search(CountedCompleter<?> parent, int[] values, int from, int to, AtomicInteger found) {
            super(parent);
            this.values = values;
            this.from = from;
            this.to = to;
            this.found = found;
        }

        @Override
        public void compute() {
            int low = from;
            int high = to;
            while (high - low > 50) {
                int middle = (low + high) >>> 1;
                addToPendingCount(1);
                new Search(this, values, middle, high, found).fork();
                high = middle;
            }
            for (int i = low; i < high; i++) {
                if (values[i] % 7 == 0) {
                    found.incrementAndGet();
                }
            }
            tryComplete();
        }
    }

    static class Failing extends RecursiveTask<String> {
        @Override
        protected String compute() {
            throw new IllegalStateException("broken");
        }
    }

    /** Waiting threads throw a new one of these with the original as its cause. */
    public static class WithCause extends RuntimeException {
        public WithCause(String message) {
            super(message);
        }

        public WithCause(Throwable cause) {
            super(cause);
        }
    }

    public static class WithoutParameters extends RuntimeException {
        public WithoutParameters() {
            super("made again");
        }

        WithoutParameters(String message) {
            super(message);
        }
    }

    /** The JDK has no access to it. */
    static class NotPublic extends RuntimeException {
        public NotPublic(String message) {
            super(message);
        }

        public NotPublic(Throwable cause) {
            super(cause);
        }
    }

    public static void main(String[] args) throws Exception {
        pool();
        completers();
        failures();
        copies();
        submissions();
        asyncMode();
        factory();
        common();
        blocking();
        outside();
    }

    private static void pool() throws Exception {
        ForkJoinPool pool = new ForkJoinPool(4);
        System.out.println(pool.getParallelism() + " " + pool.getAsyncMode() + " " + pool.isShutdown());
        System.out.println(pool.invoke(new Fibonacci(20)));
        long[] values = new long[10_000];
        for (int round = 0; round < 20; round++) {
            pool.invoke(new Increment(values, 0, values.length));
        }
        long sum = 0;
        for (long value : values) {
            sum += value;
        }
        System.out.println(sum);
        ForkJoinTask<Integer> submitted = pool.submit(new Fibonacci(15));
        System.out.println(submitted.get() + " " + submitted.isDone() + " " + submitted.isCompletedNormally());
        System.out.println(pool.awaitQuiescence(10, TimeUnit.SECONDS) + " " + pool.hasQueuedSubmissions());
        pool.shutdown();
        System.out.println(pool.awaitTermination(10, TimeUnit.SECONDS) + " " + pool.isTerminated() + " " + pool.isShutdown());
        try {
            pool.submit(() -> 1);
        } catch (RejectedExecutionException e) {
            System.out.println("rejected");
        }
    }

    private static void completers() {
        int[] values = new int[5000];
        for (int i = 0; i < values.length; i++) {
            values[i] = i;
        }
        AtomicInteger found = new AtomicInteger();
        ForkJoinPool pool = new ForkJoinPool(3);
        pool.invoke(new Search(null, values, 0, values.length, found));
        System.out.println(found.get());
        pool.shutdownNow();
    }

    private static void failures() throws Exception {
        ForkJoinPool pool = new ForkJoinPool(2);
        try {
            pool.invoke(new Failing());
        } catch (IllegalStateException e) {
            System.out.println("invoke " + e.getMessage());
        }
        ForkJoinTask<String> task = pool.submit(new Failing());
        try {
            task.get();
        } catch (ExecutionException e) {
            Throwable cause = e.getCause();
            while (cause.getCause() != null) {
                cause = cause.getCause();
            }
            System.out.println("get " + cause.getMessage() + " " + task.isCompletedAbnormally());
        }
        CountDownLatch gate = new CountDownLatch(1);
        ForkJoinTask<?> blocked = pool.submit(() -> {
            try {
                gate.await();
            } catch (InterruptedException e) {
                System.out.println("interrupted");
            }
        });
        System.out.println(blocked.isDone());
        gate.countDown();
        blocked.join();
        ForkJoinTask<Integer> cancelled = new Fibonacci(3);
        System.out.println(cancelled.cancel(true) + " " + cancelled.isCancelled());
        pool.shutdown();
        System.out.println(pool.awaitTermination(10, TimeUnit.SECONDS));
    }

    private static void copies() throws Exception {
        ForkJoinPool pool = new ForkJoinPool(1);
        RuntimeException[] errors = {
            new WithCause("one"), new WithoutParameters("two"), new NotPublic("three"),
            new IllegalStateException("four"), new NullPointerException("five"), new ArithmeticException(),
            new ConcurrentModificationException("six"), new CompletionException("seven", null)};
        for (RuntimeException error : errors) {
            ForkJoinTask<?> task = pool.submit(new RecursiveAction() {
                @Override
                protected void compute() {
                    throw error;
                }
            });
            while (!task.isDone()) {
                Thread.sleep(1);
            }
            try {
                task.join();
            } catch (RuntimeException e) {
                System.out.println(e + ", caused by " + e.getCause() + " " + (e == error));
            }
        }
        pool.shutdown();
    }

    private static void submissions() throws Exception {
        ForkJoinPool pool = new ForkJoinPool(3);
        List<Callable<Integer>> calls = new ArrayList<>();
        for (int i = 0; i < 10; i++) {
            int number = i;
            calls.add(() -> number * number);
        }
        int total = 0;
        for (Future<Integer> result : pool.invokeAll(calls)) {
            total += result.get();
        }
        System.out.println(total + " " + (pool.invokeAny(calls) >= 0));
        AtomicLong count = new AtomicLong();
        for (int i = 0; i < 1000; i++) {
            pool.execute(count::incrementAndGet);
        }
        Future<String> last = pool.submit(() -> {}, "last");
        System.out.println(last.get());
        pool.awaitQuiescence(10, TimeUnit.SECONDS);
        System.out.println(count.get());
        pool.shutdown();
    }

    private static void asyncMode() throws Exception {
        ExecutorService pool = Executors.newWorkStealingPool(2);
        System.out.println(pool instanceof ForkJoinPool);
        System.out.println(pool.submit(() -> Thread.currentThread() instanceof ForkJoinWorkerThread).get());
        System.out.println(pool.submit(() -> Thread.currentThread().isDaemon()).get());
        pool.shutdown();
        System.out.println(pool.awaitTermination(10, TimeUnit.SECONDS));
    }

    static class Worker extends ForkJoinWorkerThread {
        static final AtomicInteger started = new AtomicInteger();

        Worker(ForkJoinPool pool) {
            super(pool);
            setName("own-worker");
        }

        @Override
        protected void onStart() {
            super.onStart();
            started.incrementAndGet();
        }
    }

    private static void factory() throws Exception {
        ForkJoinPool pool = new ForkJoinPool(2, Worker::new, (thread, error) -> {}, true);
        System.out.println(pool.submit(() -> Thread.currentThread().getName() + " "
            + (((ForkJoinWorkerThread) Thread.currentThread()).getPool() == ForkJoinTask.getPool())).get());
        System.out.println((Worker.started.get() > 0) + " " + pool.getAsyncMode());
        pool.shutdown();
    }

    private static void common() throws Exception {
        ForkJoinPool pool = ForkJoinPool.commonPool();
        System.out.println(pool == ForkJoinPool.commonPool());
        System.out.println(new Fibonacci(18).invoke() + " " + new Fibonacci(12).fork().join());
        CompletableFuture<Integer> future = CompletableFuture.supplyAsync(() -> 20).thenApplyAsync(n -> n + 1);
        System.out.println(future.get());
        pool.shutdown();
        System.out.println(pool.isShutdown());
    }

    private static void blocking() throws Exception {
        ForkJoinPool pool = new ForkJoinPool(1);
        CountDownLatch gate = new CountDownLatch(1);
        ForkJoinTask<String> waits = pool.submit(() -> {
            ForkJoinPool.managedBlock(new ForkJoinPool.ManagedBlocker() {
                @Override
                public boolean block() throws InterruptedException {
                    gate.await();
                    return true;
                }

                @Override
                public boolean isReleasable() {
                    return gate.getCount() == 0;
                }
            });
            return "released";
        });
        // The pool has one worker, which waits, so this needs another.
        pool.submit(gate::countDown).get();
        System.out.println(waits.get());
        pool.shutdown();
    }

    private static void outside() {
        System.out.println(ForkJoinTask.inForkJoinPool() + " " + ForkJoinTask.getPool() + " "
            + ForkJoinTask.getQueuedTaskCount());
        ForkJoinTask<String> adapted = ForkJoinTask.adapt(() -> "adapted");
        System.out.println(adapted.invoke());
        try {
            new ForkJoinPool(0);
        } catch (IllegalArgumentException e) {
            System.out.println("illegal");
        }
    }
}

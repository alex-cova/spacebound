import java.util.concurrent.ForkJoinPool;
import java.util.concurrent.TimeUnit;

/** What happens to an exception that a thread does not catch. */
public class ThreadHandlers {
    public static void main(String[] args) throws Exception {
        Thread own = new Thread(() -> {
            throw new IllegalStateException("first");
        }, "own");
        System.out.println(own.getUncaughtExceptionHandler() == null);
        Thread.UncaughtExceptionHandler handler = (thread, error) ->
            System.out.println("handler " + thread.getName() + " " + error);
        own.setUncaughtExceptionHandler(handler);
        System.out.println(own.getUncaughtExceptionHandler() == handler);
        own.start();
        own.join();

        Thread failing = new Thread(() -> {
            throw new IllegalStateException("second");
        }, "failing");
        failing.setUncaughtExceptionHandler((thread, error) -> {
            throw new IllegalArgumentException("ignored");
        });
        failing.start();
        failing.join();

        run("printed");
        // The group of a thread prints too.
        Thread self = Thread.currentThread();
        self.getUncaughtExceptionHandler().uncaughtException(self, new RuntimeException("by hand"));

        ForkJoinPool pool = new ForkJoinPool(
            1, ForkJoinPool.defaultForkJoinWorkerThreadFactory,
            (thread, error) -> System.out.println("pool " + error.getMessage()), false);
        pool.execute(() -> {
            throw new IllegalStateException("third");
        });
        pool.shutdown();
        System.out.println(pool.awaitTermination(10, TimeUnit.SECONDS));

        System.out.println(Thread.getDefaultUncaughtExceptionHandler() == null);
        Thread.setDefaultUncaughtExceptionHandler((thread, error) ->
            System.out.println("default " + thread.getName() + " " + error.getMessage()));
        run("again");
        throw new IllegalStateException("end");
    }

    private static void run(String name) throws InterruptedException {
        Thread thread = new Thread(name) {
            @Override
            public void run() {
                throw new IllegalStateException("in " + name);
            }
        };
        thread.start();
        thread.join();
    }
}

import java.text.Collator;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ThreadFactory;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/** Threads from builders, virtual and not, and texts in the order of a language. */
public class VirtualThreads {
    static final InheritableThreadLocal<String> INHERITED = new InheritableThreadLocal<>();

    static String about(Thread thread) {
        return thread.getName() + "|" + thread.isVirtual() + "|" + thread.isDaemon() + "|" + thread.getPriority() + "|"
                + thread.getThreadGroup().getName() + "|" + thread.getClass().getName();
    }

    static void virtual() throws Exception {
        CountDownLatch go = new CountDownLatch(1);
        Thread named = Thread.ofVirtual().name("worker").unstarted(() -> {
            try {
                go.await();
            } catch (InterruptedException e) {
                System.out.println("interrupted " + Thread.currentThread().isInterrupted());
            }
        });
        System.out.println(about(named) + "|" + named.getState());
        System.out.println(named.toString().replaceAll("#\\d+", "#"));
        named.start();
        while (named.getState() != Thread.State.WAITING) {
            Thread.sleep(1);
        }
        System.out.println(named.toString().replaceAll("#\\d+", "#"));
        named.interrupt();
        named.join();
        System.out.println(named.getState() + " " + named.isAlive() + " " + named.threadId() / 1000);
        try {
            named.setDaemon(false);
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        named.setPriority(9);
        System.out.println(named.getPriority());

        AtomicInteger sum = new AtomicInteger();
        List<Thread> many = new ArrayList<>();
        for (int i = 0; i < 200; i++) {
            int n = i;
            many.add(Thread.startVirtualThread(() -> sum.addAndGet(n)));
        }
        for (Thread thread : many) {
            thread.join();
        }
        System.out.println(sum + " [" + many.get(0).getName() + "]");
    }

    static void platform() throws Exception {
        INHERITED.set("from main");
        Thread.Builder.OfPlatform builder = Thread.ofPlatform().name("p-", 3).daemon().priority(7);
        Thread first = builder.unstarted(() -> System.out.println(INHERITED.get()));
        System.out.println(about(first));
        first.start();
        first.join();
        Thread second = builder.inheritInheritableThreadLocals(false).unstarted(() -> System.out.println(INHERITED.get()));
        System.out.println(first.getThreadGroup() + " " + about(second));
        second.start();
        second.join();
        ThreadFactory factory = Thread.ofVirtual().name("v", 0)
                .uncaughtExceptionHandler((thread, e) -> System.out.println(thread.getName() + ": " + e)).factory();
        for (int i = 0; i < 2; i++) {
            Thread thread = factory.newThread(() -> {
                throw new IllegalStateException("on purpose");
            });
            thread.start();
            thread.join();
        }
    }

    static void executors() throws Exception {
        try (ExecutorService executor = Executors.newVirtualThreadPerTaskExecutor()) {
            List<Future<Integer>> results = new ArrayList<>();
            for (int i = 0; i < 50; i++) {
                int n = i;
                results.add(executor.submit(() -> {
                    Thread.sleep(5);
                    return Thread.currentThread().isVirtual() ? n : -1;
                }));
            }
            int sum = 0;
            for (Future<Integer> result : results) {
                sum += result.get();
            }
            System.out.println(sum + " " + executor.isShutdown());
            String any = executor.invokeAny(List.of(() -> "any"));
            System.out.println(any);
        }
        ExecutorService platform = Executors.newThreadPerTaskExecutor(Thread.ofPlatform().name("t-", 0).factory());
        Future<String> name = platform.submit(() -> Thread.currentThread().getName());
        System.out.println(name.get());
        Future<?> sleeper = platform.submit(() -> {
            Thread.sleep(100_000);
            return null;
        });
        System.out.println(platform.shutdownNow().size() + " " + platform.awaitTermination(5, TimeUnit.SECONDS));
        try {
            sleeper.get();
        } catch (ExecutionException e) {
            System.out.println(e.getCause());
        }
        try {
            platform.submit(() -> { });
        } catch (RejectedExecutionException e) {
            System.out.println("no more tasks");
        }
    }

    static void sorted(Locale locale, String... words) {
        Collator collator = Collator.getInstance(locale);
        Arrays.sort(words, collator);
        System.out.println(locale + " " + String.join(" ", words));
    }

    public static void main(String[] args) throws Exception {
        virtual();
        platform();
        executors();
        sorted(Locale.ENGLISH, "zebra", "Äpfel", "apple", "Apple", "côté", "cote", "coté", "côte");
        sorted(Locale.CANADA_FRENCH, "zebra", "côté", "cote", "coté", "côte");
        sorted(Locale.of("es"), "nube", "ñu", "oso", "Ñandú", "nz");
        sorted(Locale.of("sv"), "ö", "z", "å", "ä", "a");
        Collator primary = Collator.getInstance(Locale.GERMAN);
        primary.setStrength(Collator.PRIMARY);
        System.out.println(primary.equals("Straße", "STRASSE") + " " + primary.compare("a", "Ä"));
    }
}

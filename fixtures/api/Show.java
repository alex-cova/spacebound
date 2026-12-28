import java.lang.annotation.Annotation;
import java.lang.reflect.Member;
import java.util.Arrays;
import java.util.Collection;
import java.util.Comparator;
import java.util.Enumeration;
import java.util.IdentityHashMap;
import java.util.Iterator;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CancellationException;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ForkJoinPool;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.stream.BaseStream;

/** Prints what the calls of GenerateCalls answer, so that two runs can be compared. */
public final class Show {
    /**
     * On the JVM, the numbers of calls that take long or use up its memory go to standard error. For one that does
     * not come back, that is the number of the call before it. Any program ends at such a call and says so, though
     * it waits longer.
     */
    private static final boolean FINDS_UNFIT = System.getProperty("unfit") != null;

    private static final long PATIENCE = FINDS_UNFIT ? 3_000_000_000L : 60_000_000_000L;

    private static volatile long last = System.nanoTime();
    private static volatile int id = -1;

    static {
        Thread caller = Thread.currentThread();
        Thread watch = new Thread(() -> {
            while (true) {
                if (System.nanoTime() - last > PATIENCE) {
                    System.err.println(">" + id);
                    for (StackTraceElement element : caller.getStackTrace()) {
                        System.err.println("\tat " + element);
                    }
                    Runtime.getRuntime().halt(3);
                }
                try {
                    Thread.sleep(200);
                } catch (InterruptedException e) {
                    return;
                }
            }
        });
        watch.setDaemon(true);
        watch.start();
    }

    private Show() {}

    static void member(String name) {
        System.out.println("# " + name);
    }

    static void end() {
        System.out.println("# end");
    }

    private static void line(int number, String text, boolean isUnfit) {
        if (FINDS_UNFIT) {
            // Printing one member after the other needs no line for each call, so the watcher knows the last one.
            if (isUnfit || System.nanoTime() - last > 300_000_000L) {
                System.err.println(number);
            }
        } else {
            System.out.println(number + " " + text);
        }
        last = System.nanoTime();
        id = number;
    }

    static void value(int number, Object value) {
        String text;
        try {
            text = text(value, 0);
        } catch (Throwable e) {
            error(number, e);
            return;
        }
        line(number, text, false);
    }

    static void error(int number, Throwable e) {
        boolean isUnfit = e instanceof VirtualMachineError;
        String message = e instanceof NullPointerException || isUnfit ? "" : " " + clean(String.valueOf(e.getMessage()));
        line(number, "! " + e.getClass().getName() + message, isUnfit);
    }

    /** Gives another thread the time to finish a task. */
    private static void settle(CompletableFuture<?> future) {
        try {
            future.get(250, TimeUnit.MILLISECONDS);
        } catch (ExecutionException | TimeoutException | InterruptedException | CancellationException e) {
            // The text says how it ended.
        }
    }

    /** Without the numbers that say which object it is, and visible characters only. */
    private static String clean(String text) {
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < text.length() && out.length() < 400; i++) {
            char c = text.charAt(i);
            if (c == '@' && i + 1 < text.length() && isHex(text.charAt(i + 1))) {
                int end = i + 1;
                while (end < text.length() && isHex(text.charAt(end))) {
                    end++;
                }
                if (end - i > 4) {
                    out.append("@?");
                    i = end - 1;
                    continue;
                }
            }
            if (text.startsWith("$$Lambda", i)) {
                out.append("$$Lambda");
                while (i + 1 < text.length() && ", ]})@".indexOf(text.charAt(i + 1)) < 0) {
                    i++;
                }
            } else if (c < ' ' || c > '~') {
                out.append("\\u").append(Integer.toHexString(c | 0x10000).substring(1));
            } else {
                out.append(c);
            }
        }
        return out.toString();
    }

    private static boolean isHex(char c) {
        return c >= '0' && c <= '9' || c >= 'a' && c <= 'f';
    }

    private static String text(Object value, int depth) {
        if (value instanceof CompletableFuture<?> future) {
            settle(future);
        } else if (value instanceof ForkJoinPool) {
            return clean(value.toString().replaceAll("(size|active|running|steals|tasks|submissions) = \\d+", "$1 = ?"));
        }
        if (value == null) {
            return "null";
        }
        if (value instanceof String || value instanceof Character) {
            return '"' + clean(value.toString()) + '"';
        }
        if (value instanceof Class<?> type) {
            return type.getName();
        }
        if (value instanceof BaseStream<?, ?> stream) {
            return "stream " + elements(stream.iterator(), depth);
        }
        if (value instanceof Iterator<?> iterator) {
            return "iterator " + elements(iterator, depth);
        }
        if (value instanceof Enumeration<?> enumeration) {
            return "enumeration " + elements(enumeration.asIterator(), depth);
        }
        if (value instanceof Map.Entry<?, ?> entry) {
            return text(entry.getKey(), depth) + "=" + text(entry.getValue(), depth);
        }
        // The order of these is another in every run.
        boolean fixed = value.getClass().getName().startsWith("java.util.ImmutableCollections");
        if (value instanceof Set<?> set && fixed) {
            return set.stream().map(element -> text(element, depth + 1)).sorted().toList().toString();
        }
        if (value instanceof Map<?, ?> map && (fixed || value instanceof IdentityHashMap)) {
            return map.entrySet().stream().map(entry -> text(entry, depth)).sorted().toList().toString();
        }
        if (value instanceof Collection<?> collection && depth < 3) {
            return elements(collection.iterator(), depth);
        }
        if (value instanceof Throwable e) {
            return e.getClass().getName() + ": " + text(e.getMessage(), depth);
        }
        if (value instanceof Member[] || value instanceof Class<?>[] || value instanceof Annotation[]) {
            // The JVM lists the members of a class in no fixed order.
            Object[] members = ((Object[]) value).clone();
            Arrays.sort(members, Comparator.comparing(String::valueOf));
            return elements(Arrays.asList(members).iterator(), depth);
        }
        if (value.getClass().isArray()) {
            return value instanceof Object[] array ? elements(Arrays.asList(array).iterator(), depth)
                    : value instanceof int[] array ? clean(Arrays.toString(array))
                    : value instanceof long[] array ? clean(Arrays.toString(array))
                    : value instanceof byte[] array ? clean(Arrays.toString(array))
                    : value instanceof char[] array ? clean(Arrays.toString(array))
                    : value instanceof short[] array ? clean(Arrays.toString(array))
                    : value instanceof boolean[] array ? clean(Arrays.toString(array))
                    : value instanceof float[] array ? clean(Arrays.toString(array))
                    : clean(Arrays.toString((double[]) value));
        }
        return clean(value.toString());
    }

    private static String elements(Iterator<?> iterator, int depth) {
        StringBuilder text = new StringBuilder("[");
        for (int i = 0; i < 12 && iterator.hasNext(); i++) {
            text.append(i == 0 ? "" : ", ").append(depth > 3 ? "..." : text(iterator.next(), depth + 1));
        }
        return text.append(']').toString();
    }
}

import java.util.ArrayList;
import java.util.List;

/** Each call keeps its own record for traces. The list of them has to be right after every way out of a method. */
public class Traces {
    int[] numbers;
    Traces next;
    static int depth;

    // Methods that call nothing need no record, unless they throw.
    int first() { return numbers[0]; }
    Traces next() { return next; }
    int length() { return numbers.length; }

    static void show(String what, Throwable t) {
        StringBuilder text = new StringBuilder(what).append(": ").append(t.getClass().getSimpleName());
        for (StackTraceElement e : t.getStackTrace()) text.append(' ').append(e.getMethodName()).append(':').append(e.getLineNumber());
        System.out.println(text);
    }

    static void here(String what) { show(what, new Exception()); }

    static int thrower(int n) {
        if (n == 0) throw new IllegalStateException();
        return thrower(n - 1)
            + 1;
    }

    static int caught(int n) {
        try {
            return thrower(n);
        } catch (IllegalStateException e) {
            show("caught " + n, e);
            here("after the catch");
            return n;
        } finally {
            here("finally");
        }
    }

    synchronized void locked() { throw new UnsupportedOperationException(); }

    static class Failing {
        static int value = thrower(1);
    }

    // The handler covers the start of the method, where a full stack shows.
    static int bottomless() {
        try {
            depth++;
            return bottomless() + 1;
        } catch (StackOverflowError e) {
            return 0;
        }
    }

    static void deep(int n) {
        if (n == 0) here("deep"); else deep(n - 1);
    }

    public static void main(String[] args) throws Exception {
        Traces t = new Traces();
        t.next = t;
        try { t.first(); } catch (NullPointerException e) { show("first", e); }
        try { t.next().next().length(); } catch (NullPointerException e) { show("length", e); }
        t.numbers = new int[0];
        try { t.first(); } catch (ArrayIndexOutOfBoundsException e) { show("empty", e); }
        System.out.println(t.length());
        System.out.println(caught(0) + caught(3));
        here("main");
        try { t.locked(); } catch (UnsupportedOperationException e) { show("locked", e); }
        try { t.locked(); } catch (UnsupportedOperationException e) { show("locked again", e); }
        try { System.out.println(Failing.value); } catch (ExceptionInInitializerError e) { show("failing", e.getCause()); }
        here("after the class");

        bottomless();
        System.out.println(depth > 500);
        here("after the full stack");
        deep(3);

        List<Runnable> tasks = new ArrayList<>();
        for (int i = 0; i < 3; i++) { int n = i; tasks.add(() -> { try { thrower(n); } catch (IllegalStateException e) { System.out.println(e.getStackTrace().length - new Exception().getStackTrace().length); } }); }
        for (Runnable task : tasks) task.run();
        Thread[] threads = new Thread[4];
        int[] sums = new int[threads.length];
        for (int i = 0; i < threads.length; i++) {
            int n = i;
            threads[i] = new Thread(() -> { for (int k = 0; k < 2000; k++) { try { thrower(k % 7); } catch (IllegalStateException e) { sums[n] += e.getStackTrace()[k % 7].getLineNumber(); } } });
            threads[i].start();
        }
        for (Thread thread : threads) thread.join();
        System.out.println(java.util.Arrays.toString(sums));
        here("end");
    }
}

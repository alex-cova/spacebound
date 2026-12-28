import java.util.concurrent.CountDownLatch;
import java.util.function.IntUnaryOperator;

/** Which line a trace has where calls look alike, which optimized code likes to make one of. */
public class TraceLines {
    interface Shape { int area(int side); }

    record Square(int side) implements Shape {
        public int area(int factor) {
            if (factor < 0) throw new IllegalArgumentException("negative");
            return side * side * factor;
        }
    }

    interface Taker {
        void take(int n);

        /** Both calls are the last of the method and look alike. */
        static void either(Taker taker, boolean first, int n) {
            if (first)
                taker.take(n);
            else
                taker.take(n);
        }
    }

    static void show(Throwable t) {
        StringBuilder text = new StringBuilder(t.getClass().getSimpleName());
        for (StackTraceElement e : t.getStackTrace()) {
            if (e.getClassName().startsWith("java.") || e.getClassName().startsWith("jdk.")) continue;
            text.append(' ').append(e.getMethodName()).append(':').append(e.getLineNumber());
        }
        System.out.println(text);
    }

    static int pick(int[] a, int which) {
        int n = 0;
        if (which == 0)
            n += a[a.length];
        else if (which == 1)
            n += a[a.length];
        else if (which == 2)
            n += a[a.length];
        else
            n += a[a.length];
        return n;
    }

    static int length(String a, String b, int which) {
        switch (which) {
            case 0:
                return a.length();
            case 1:
                return b.length();
            case 2:
                return a.length() + b.length();
            default:
                return 0;
        }
    }

    static int twice(Shape s, int n) {
        int first = s.area(n);
        int second = s.area(n - 5);
        return first + second;
    }

    static int loop(IntUnaryOperator f) {
        int sum = 0;
        for (int i = 0; i < 100; i++) {
            sum += f.applyAsInt(i);
            sum += f.applyAsInt(-i);
        }
        return sum;
    }

    static int check(int n) {
        if (n == 41) throw new ArithmeticException();
        if (n == -57) throw new ArithmeticException();
        return n % 3;
    }

    static void wait(CountDownLatch ready, CountDownLatch end) {
        ready.countDown();
        try {
            end.await();
        } catch (InterruptedException e) {
            show(e);
        }
    }

    public static void main(String[] args) throws Exception {
        int[] a = new int[2];
        for (int i = 0; i < 4; i++) {
            try { pick(a, i); } catch (ArrayIndexOutOfBoundsException e) { show(e); }
        }
        for (int i = 0; i < 3; i++) {
            try { System.out.println(length(i == 2 ? "x" : null, null, i)); } catch (NullPointerException e) { show(e); }
        }
        Shape s = new Square(3);
        System.out.println(twice(s, 7));
        try { twice(s, 2); } catch (IllegalArgumentException e) { show(e); }
        try { twice(s, -2); } catch (IllegalArgumentException e) { show(e); }
        try { twice(null, 1); } catch (NullPointerException e) { show(e); }
        Taker taker = n -> check(n);
        Taker proxy = (Taker) java.lang.reflect.Proxy.newProxyInstance(TraceLines.class.getClassLoader(),
            new Class<?>[] {Taker.class}, (self, method, arguments) -> { throw new ArithmeticException(); });
        for (boolean first : new boolean[] {true, false}) {
            try { Taker.either(taker, first, 41); } catch (ArithmeticException e) { show(e); }
            try {
                Taker.either(proxy, first, 1);
            } catch (ArithmeticException e) {
                for (StackTraceElement at : e.getStackTrace()) {
                    if (at.getMethodName().equals("either")) System.out.println(at);
                }
            }
        }
        try { loop(TraceLines::check); } catch (ArithmeticException e) { show(e); }
        try { loop(n -> n == -30 ? check(-57) : 1); } catch (ArithmeticException e) { show(e); }

        Exception made = new Exception("made");
        made.setStackTrace(new StackTraceElement[] {new StackTraceElement("a.B", "c", "B.java", 7), new StackTraceElement("d.E", "f", null, -2)});
        made.printStackTrace(System.out);

        CountDownLatch ready = new CountDownLatch(1), end = new CountDownLatch(1);
        Thread waits = new Thread(() -> wait(ready, end));
        waits.start();
        ready.await();
        while (waits.getState() != Thread.State.WAITING) Thread.sleep(1);
        for (StackTraceElement e : waits.getStackTrace()) {
            if (e.getClassName().equals("TraceLines")) System.out.println(e);
        }
        end.countDown();
        waits.join();
        System.out.println(waits.getStackTrace().length);

        Thread spins = new Thread(() -> { while (!Thread.currentThread().isInterrupted()) spin(3); });
        spins.start();
        boolean seen = false;
        while (!seen) {
            for (StackTraceElement e : spins.getStackTrace()) seen |= e.getMethodName().equals("spin");
        }
        System.out.println("seen");
        spins.interrupt();
        spins.join();

        try {
            TraceLines.class.getDeclaredMethod("check", int.class).invoke(null, 41);
        } catch (java.lang.reflect.InvocationTargetException e) {
            show(e.getCause());
        }
        Throwable cause = new IllegalStateException("outer", new RuntimeException("inner"));
        cause.printStackTrace(System.out);
    }

    static int spin(int n) { return n == 0 ? 0 : spin(n - 1) + spin(n - 1); }
}

// An exception that escapes a worker thread (a Thread subclass, so there is no lambda
// frame): the default handler prints "Exception in thread "worker-7"" and the trace on
// stderr, main continues, the exit status stays 0. Also a per-thread
// UncaughtExceptionHandler and the default handler set by the program.
public class UncaughtThread {
    static class Worker extends Thread {
        Worker() { super("worker-7"); }
        @Override public void run() { fail(3); }
        void fail(int n) { throw new UnsupportedOperationException("worker failed " + n); }
    }
    static class Worker2 extends Thread {
        Worker2(String name) { super(name); }
        @Override public void run() { throw new IllegalArgumentException("handled " + getName()); }
    }
    public static void main(String[] args) throws Exception {
        Worker w = new Worker();
        w.start();
        w.join();
        System.out.println("main continues, worker state " + w.getState() + " alive=" + w.isAlive());
        Worker2 w2 = new Worker2("w2");
        w2.setUncaughtExceptionHandler((t, e) -> System.out.println("handler got " + e.getMessage() + " in " + t.getName()));
        w2.start();
        w2.join();
        Thread.setDefaultUncaughtExceptionHandler((t, e) -> System.out.println("default handler got " + e.getMessage() + " in " + t.getName()));
        Worker2 w3 = new Worker2("w3");
        w3.start();
        w3.join();
        System.out.println("done");
    }
}

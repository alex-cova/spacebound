import java.util.Map;
import java.util.concurrent.CountDownLatch;

/** What a thread is doing, asked by itself and by others. */
public class ThreadTraces {
    static final CountDownLatch STARTED = new CountDownLatch(1);
    static volatile boolean done;

    static void waits() {
        STARTED.countDown();
        while (!done) {
            Thread.onSpinWait();
        }
    }

    static StackTraceElement[] mine() {
        return Thread.currentThread().getStackTrace();
    }

    static void show(StackTraceElement[] trace, String upTo) {
        for (StackTraceElement call : trace) {
            if (call.getClassName().contains("$$Lambda") || call.getClassName().startsWith("java.") && !call.getMethodName().equals(upTo)) {
                continue;
            }
            System.out.println(call.getModuleName() + " " + call.getClassName() + "." + call.getMethodName() + " " + call.getFileName());
        }
    }

    public static void main(String[] args) throws Exception {
        show(mine(), "getStackTrace");
        Thread thread = new Thread(ThreadTraces::waits, "waiting");
        System.out.println(thread.getStackTrace().length);
        thread.start();
        STARTED.await();
        show(thread.getStackTrace(), "run");
        Map<Thread, StackTraceElement[]> all = Thread.getAllStackTraces();
        System.out.println(all.containsKey(thread) + " " + all.containsKey(Thread.currentThread()));
        show(all.get(thread), "run");
        done = true;
        thread.join();
        System.out.println(thread.getStackTrace().length + " " + Thread.getAllStackTraces().containsKey(thread));
    }
}

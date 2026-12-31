import java.time.Duration;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.locks.LockSupport;

/** Virtual thread mount, yield, park and lifecycle paths. */
public class VirtualThreadPaths {
    static volatile Thread worker;
    static volatile int yields;

    public static void main(String[] args) throws Exception {
        Thread main = Thread.currentThread();
        System.out.println("main=" + main.isVirtual() + " " + main.getState());
        CountDownLatch started = new CountDownLatch(1);
        CountDownLatch release = new CountDownLatch(1);
        Thread v = Thread.ofVirtual().name("vt-paths").unstarted(() -> {
            Thread self = Thread.currentThread();
            System.out.println("worker=" + (self == worker) + " " + self.isVirtual() + " " + self.getName()
                    + " " + self.getState());
            for (int i = 0; i < 5; i++) {
                Thread.yield();
            }
            yields = 5;
            LockSupport.parkNanos(1_000_000L);
            started.countDown();
            try {
                Thread.sleep(5);
                release.await();
            } catch (InterruptedException e) {
                System.out.println("worker-interrupted");
            }
            System.out.println("workerExit=" + self.getState() + " " + self.isInterrupted());
        });
        worker = v;
        System.out.println("new=" + v.getState() + " " + v.isAlive() + " "
                + (v.hashCode() == (int) v.threadId()) + " " + v.equals(v) + " " + v.isVirtual());
        v.start();
        started.await();
        long deadline = System.currentTimeMillis() + 3000;
        while (v.getState() != Thread.State.WAITING && System.currentTimeMillis() < deadline) {
            Thread.sleep(1);
        }
        System.out.println("waiting=" + v.getState());
        release.countDown();
        v.join();
        System.out.println("joined=" + v.getState() + " " + v.isAlive() + " " + yields);
        System.out.println("joinDuration=" + v.join(Duration.ofMillis(10)));
        Thread fresh = Thread.ofPlatform().unstarted(() -> {});
        try {
            fresh.join();
        } catch (Throwable e) {
            System.out.println("newJoin=" + e.getClass().getName() + ":" + e.getMessage());
        }
        // Gone in JDK 22.
        if (Runtime.version().feature() < 22) try { fresh.countStackFrames(); } catch (UnsupportedOperationException e) { System.out.println("frames=unsupported"); }
        try {
            Thread.sleep(1, -1);
        } catch (Throwable e) {
            System.out.println("sleepNanos=" + e.getClass().getName() + ":" + e.getMessage());
        }
        try {
            Thread.sleep(-1, 0);
        } catch (Throwable e) {
            System.out.println("sleepMillis=" + e.getClass().getName() + ":" + e.getMessage());
        }
        try {
            v.join(-1, 0);
        } catch (Throwable e) {
            System.out.println("joinMillis=" + e.getClass().getName() + ":" + e.getMessage());
        }
        Thread.yield();
        System.out.println("done");
    }
}

import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import sun.misc.Signal;

/** A program goes on after main until its last thread ends, here by a signal, and then runs its hooks. */
public class ProgramEnd {
    static void sleep(int millis) {
        try {
            Thread.sleep(millis);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }

    public static void main(String[] args) throws Exception {
        Thread main = Thread.currentThread();
        CountDownLatch handled = new CountDownLatch(1);
        Signal.handle(new Signal("USR1"), signal -> {
            System.out.println(signal + " " + signal.getNumber() + " in " + Thread.currentThread().getName());
            handled.countDown();
        });
        Signal.raise(new Signal("USR1"));
        System.out.println(handled.await(5, TimeUnit.SECONDS));
        try {
            Signal.handle(new Signal("SEGV"), signal -> { });
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        try {
            new Signal("NOTHING");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }

        Thread daemon = new Thread(() -> sleep(100_000));
        daemon.setDaemon(true);
        daemon.start();
        Runtime.getRuntime().addShutdownHook(new Thread(() -> System.out.println("hook, main is " + main.getState())));
        new Thread(() -> {
            try {
                main.join();
            } catch (InterruptedException e) {
                System.out.println(e);
            }
            System.out.println("main is alive: " + main.isAlive() + " " + main.getState());
            new Thread(() -> {
                sleep(50);
                System.out.println("last");
                Signal.raise(new Signal("TERM"));
                sleep(100_000);
            }).start();
        }).start();
        System.out.println("main ends");
    }
}

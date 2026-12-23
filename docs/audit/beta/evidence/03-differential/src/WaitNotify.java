public class WaitNotify {
    static final Object lock = new Object();
    static boolean ready = false;

    public static void main(String[] args) throws Exception {
        Thread waiter = new Thread(() -> {
            synchronized (lock) {
                while (!ready) {
                    try {
                        lock.wait(1000);
                    } catch (InterruptedException e) {
                        System.out.println("interrupted");
                        return;
                    }
                }
                System.out.println("waited");
            }
        });
        waiter.start();
        Thread.sleep(50);
        synchronized (lock) {
            ready = true;
            lock.notify();
        }
        waiter.join();
        System.out.println("done");
    }
}

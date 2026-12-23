package feature;

/** `Thread.currentThread`, spawning a worker, `join`, and `Runnable`. */
final class ThreadSuite {
    static void run() {
        Thread a = Thread.currentThread();
        Thread b = Thread.currentThread();
        System.out.println("thr:id " + (a == b ? 1 : 0));
        System.out.println("thr:tid " + a.threadId());
        System.out.println("thr:ldr " + (a.getContextClassLoader() == b.getContextClassLoader() ? 1 : 0));
        int[] slot = new int[1];
        Thread worker =
                new Thread(
                        () -> {
                            slot[0] = 42;
                        },
                        "feature-worker");
        worker.start();
        try {
            worker.join();
        } catch (InterruptedException e) {
            System.out.println("thr:intr " + e.getMessage());
            Thread.currentThread().interrupt();
        }
        System.out.println("thr:join " + slot[0]);
        Runnable later =
                new Runnable() {
                    @Override
                    public void run() {
                        slot[0] = 99;
                    }
                };
        later.run();
        System.out.println("thr:run " + slot[0]);
    }
}
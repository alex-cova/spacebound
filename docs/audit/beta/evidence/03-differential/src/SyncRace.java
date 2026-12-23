public class SyncRace {
    static int counter = 0;
    static final Object lock = new Object();

    public static void main(String[] args) throws Exception {
        Thread t1 = new Thread(SyncRace::inc);
        Thread t2 = new Thread(SyncRace::inc);
        t1.start();
        t2.start();
        t1.join();
        t2.join();
        System.out.println("counter=" + counter);
    }

    static void inc() {
        for (int i = 0; i < 100000; i++) {
            synchronized (lock) {
                counter++;
            }
        }
    }
}

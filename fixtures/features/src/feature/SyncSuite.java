package feature;

/** `synchronized` methods and blocks. */
final class SyncSuite {
    static int shared;

    static synchronized void incSync() {
        shared++;
    }

    static void run() {
        synchronized (SyncSuite.class) {
            shared = 0;
        }
        incSync();
        incSync();
        System.out.println("sync " + shared);
    }
}
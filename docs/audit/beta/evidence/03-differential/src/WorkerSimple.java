public class WorkerSimple {
    public static void main(String[] args) throws Exception {
        Thread main = Thread.currentThread();
        final boolean[] same = new boolean[1];
        Thread worker = new Thread(() -> {
            same[0] = Thread.currentThread() == main;
        });
        worker.start();
        worker.join();
        System.out.println("sameAsMain=" + same[0]);
        System.out.println("mainIsMain=" + (Thread.currentThread() == main));
    }
}

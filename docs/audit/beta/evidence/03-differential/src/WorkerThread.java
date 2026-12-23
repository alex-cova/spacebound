public class WorkerThread {
    public static void main(String[] args) throws Exception {
        Thread main = Thread.currentThread();
        final boolean[] same = new boolean[1];
        final String[] names = new String[2];
        Thread worker = new Thread(() -> {
            Thread cur = Thread.currentThread();
            same[0] = cur == main;
            names[0] = cur.getName();
            names[1] = String.valueOf(cur.getId());
        }, "worker-1");
        worker.start();
        worker.join();
        System.out.println("sameAsMain=" + same[0]);
        System.out.println("workerName=" + names[0]);
        System.out.println("mainName=" + main.getName());
        System.out.println("workerTid=" + names[1]);
        System.out.println("mainTid=" + main.getId());
    }
}

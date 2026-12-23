public class WorkerThrow {
    public static void main(String[] args) throws Exception {
        Thread t = new Thread(() -> {
            throw new RuntimeException("worker-boom");
        });
        t.start();
        t.join();
        System.out.println("joined-after-worker-throw");
        System.out.println("main-still-running");
    }
}

public class InterruptNoSleepName {
    public static void main(String[] args) throws Exception {
        final boolean[] ran = new boolean[1];
        Thread t = new Thread(() -> { ran[0] = true; });
        t.start();
        t.interrupt();
        t.join();
        System.out.println("ran=" + ran[0]);
        System.out.println("isInterruptedAfterJoin=" + t.isInterrupted());
        Thread.currentThread().interrupt();
        System.out.println("mainInterrupted=" + Thread.currentThread().isInterrupted());
    }
}

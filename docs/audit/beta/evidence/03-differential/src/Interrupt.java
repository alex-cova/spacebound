public class Interrupt {
    public static void main(String[] args) throws Exception {
        Thread t = new Thread(() -> {
            try {
                Thread.sleep(5000);
                System.out.println("slept-full");
            } catch (InterruptedException e) {
                System.out.println("sleep-interrupted");
            }
            System.out.println("interruptedFlag=" + Thread.currentThread().isInterrupted());
        });
        t.start();
        Thread.sleep(50);
        t.interrupt();
        t.join();
        System.out.println("joined");
    }
}

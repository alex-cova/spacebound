/** {@code stop}, {@code suspend} and {@code resume}, which the JDK refuses, and later removes. */
public class ThreadRelics {
    static final class Worker extends Thread {
        @Override
        public void run() {
            System.out.println("ran");
        }
    }

    @SuppressWarnings({"deprecation", "removal"})
    static void ask(String name, Thread thread) {
        for (String call : new String[] {"stop", "suspend", "resume"}) {
            try {
                switch (call) {
                    case "stop" -> thread.stop();
                    case "suspend" -> thread.suspend();
                    default -> thread.resume();
                }
                System.out.println(name + " " + call + " did something");
            } catch (UnsupportedOperationException | NoSuchMethodError refused) {
                System.out.println(name + " " + call + " refused");
            }
        }
    }

    public static void main(String[] args) throws InterruptedException {
        Worker worker = new Worker();
        ask("new", worker);
        worker.start();
        worker.join();
        ask("ended", worker);
        ask("current", Thread.currentThread());
        try {
            Thread none = null;
            ask("null", none);
        } catch (NullPointerException expected) {
            System.out.println("null refused first");
        }
    }
}

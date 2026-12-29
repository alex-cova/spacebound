// System.exit inside try/finally: the finally block must not run, shutdown hooks run
// (in a thread), output printed without a trailing newline is flushed, and the exit
// status is the one passed to System.exit.
public class ExitHook {
    public static void main(String[] args) {
        Runtime.getRuntime().addShutdownHook(new Thread(() -> System.out.println("hook ran")));
        System.out.println("start");
        try {
            System.out.print("about to exit");
            System.exit(3);
        } finally {
            System.out.println("finally must not run");
        }
    }
}

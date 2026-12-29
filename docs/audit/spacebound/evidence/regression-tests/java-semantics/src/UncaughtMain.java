// An exception that escapes main: stderr trace with a cause and "... n more", exit
// status 1, stdout printed before it (including text without a trailing newline) is
// kept, and a finally block on the way out runs.
public class UncaughtMain {
    static void level3(int x) {
        if (x > 0) throw new IllegalStateException("inner problem " + x);
    }
    static void level2() { level3(2); }
    static void level1() {
        try {
            level2();
        } catch (IllegalStateException e) {
            throw new RuntimeException("outer problem", e);
        }
    }
    public static void main(String[] args) {
        System.out.println("before");
        System.out.print("partial line ");
        System.err.println("to stderr first");
        try {
            level1();
        } finally {
            System.out.println("finally runs");
        }
    }
}

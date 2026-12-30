/** String.getChars reports JDK 21 exception classes and range messages. */
public class StringGetChars {
    static void report(String what, Runnable r) {
        try {
            r.run();
            System.out.println(what + " = returned");
        } catch (Throwable t) {
            System.out.println(what + " = " + t.getClass().getName() + ": " + t.getMessage());
        }
    }

    public static void main(String[] args) {
        char[] dst = new char[2];
        report("dest", () -> "abc".getChars(0, 3, dst, 0));
        report("dest negative", () -> "abc".getChars(0, 1, dst, -1));
        report("source", () -> "abc".getChars(2, 5, dst, 0));
    }
}
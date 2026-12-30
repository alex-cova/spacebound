// Exceptions that the runtime raises from C replacements of JDK methods: the
// helpful NullPointerException message and the JDK frames of the stack trace.
public class IntrinsicNpeAndFrames {
    interface Op { void run(); }
    static void t(String name, Op op) {
        try {
            op.run();
            System.out.println(name + " = ok");
        } catch (RuntimeException e) {
            StackTraceElement top = e.getStackTrace()[0];
            System.out.println(name + " = " + e.getClass().getSimpleName() + ": " + e.getMessage() + " | top frame " + top.getClassName() + "." + top.getMethodName());
        }
    }

    public static void main(String[] args) {
        StringBuilder sb = new StringBuilder("x");
        t("sb.append((char[]) null)", () -> sb.append((char[]) null));
        t("sb.insert(0, (char[]) null)", () -> sb.insert(0, (char[]) null));
        t("sb.indexOf(null)", () -> sb.indexOf(null));
        t("new String((byte[]) null)", () -> new String((byte[]) null));
        t("String.join(null)", () -> String.join(null, "a"));
        t("Math.negateExact", () -> Math.negateExact(Integer.MIN_VALUE));
        t("Integer.parseInt", () -> Integer.parseInt("x"));
        t("charAt", () -> "abc".charAt(9));
    }
}

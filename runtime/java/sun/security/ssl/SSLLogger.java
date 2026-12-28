package sun.security.ssl;

/** The JDK's class writes what TLS does, if a property asks for it. This one never does. */
public final class SSLLogger {
    public static final boolean isOn = never();

    /** Not a constant, which `javac` would copy. */
    private static boolean never() {
        return false;
    }

    public static boolean isOn(String options) {
        return false;
    }

    public static void severe(String message, Object... parameters) {}

    public static void warning(String message, Object... parameters) {}

    public static void info(String message, Object... parameters) {}

    public static void fine(String message, Object... parameters) {}

    public static void finer(String message, Object... parameters) {}

    public static void finest(String message, Object... parameters) {}

    public static boolean logWarning(String option, String message) {
        return false;
    }

    /** Descriptions of messages use it, which only the log asks for. */
    static String toString(Object... parameters) {
        return "";
    }
}

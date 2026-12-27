package sun.security.util;

import java.io.PrintStream;

/** The JDK's class writes what security code does, if a property asks for it. This one never does. */
public class Debug {
    public static void Help() {}

    public static Debug getInstance(String option) {
        return null;
    }

    public static Debug getInstance(String option, String prefix) {
        return null;
    }

    public static boolean isOn(String option) {
        return false;
    }

    public static boolean isVerbose() {
        return false;
    }

    public void println(String message) {}

    public void println(Object object, String message) {}

    public void println() {}

    public void println(String prefix, String message) {}

    public PrintStream getPrintStream() {
        return System.err;
    }

    public static String toHexString(java.math.BigInteger number) {
        return number.toString(16);
    }

    public static String toString(byte[] bytes) {
        return bytes == null ? "(null)" : bytes.length + " bytes";
    }

    public static String toString(java.math.BigInteger number) {
        return number.toString();
    }
}

package demo;

import java.io.FileInputStream;
import java.io.IOException;

public class Failures {
    static class Refused extends IllegalStateException {
        private final int code;
        Refused(int code, Throwable cause) { super("code", cause); this.code = code; }
        @Override public String getMessage() { return "refused with " + code; }
    }

    static class Rude extends RuntimeException {
        @Override public String getMessage() { throw new IllegalStateException("no message"); }
    }

    public static int withoutMessage() { throw new UnsupportedOperationException(); }
    public static String own(int code) { throw new Refused(code, new RuntimeException("the cause")); }
    public static byte[] rude() { throw new Rude(); }
    public static void open(String path) throws IOException { new FileInputStream(path).close(); }
    public static int nothing(String text) { return text.length(); }
    public static int deep(int n) { return deep(n + 1) + 1; }
    public static int element(int index) { int[] three = new int[3]; return three[index]; }
}

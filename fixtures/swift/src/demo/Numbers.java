package demo;

public class Numbers {
    public static boolean not(boolean value) { return !value; }
    public static byte next(byte value) { return (byte) (value + 1); }
    public static short next(short value) { return (short) (value + 1); }
    public static char next(char value) { return (char) (value + 1); }
    public static int next(int value) { return value + 1; }
    public static long next(long value) { return value + 1; }
    public static float half(float value) { return value / 2; }
    public static double half(double value) { return value / 2; }
    public static int divide(int a, int b) { return a / b; }

    /** One of each, in an order that mixes registers and sizes. */
    public static String all(boolean a, byte b, short c, char d, int e, long f, float g, double h, String i, byte[] j, long k) {
        return a + " " + b + " " + c + " " + d + " " + e + " " + f + " " + g + " " + h + " " + i + " " + j.length + " " + k;
    }

    static int calls;
    public static void count() { calls++; }
    public static int counted() { return calls; }

    // Not for Swift.
    public static int sum(int... values) { return values.length; }
    public static java.util.List<String> list() { return java.util.List.of(); }
    static int hidden() { return 1; }
    public int instance() { return 1; }
}

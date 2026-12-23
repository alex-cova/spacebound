// Cross-class invokestatic target plus static-field/clinit coverage.
public class Calc {
    static int base = 100;

    static {
        base = base + 1;
    }

    public static int add(int a, int b) {
        return a + b;
    }

    public static long mul(long a, long b) {
        return a * b;
    }

    public static int getBase() {
        return base;
    }
}

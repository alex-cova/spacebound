/** Calls across classes, to methods that are inlined and methods that look alike. */
public class Inlines {
    public static void main(String[] args) {
        Point p = new Point(3, 4);
        System.out.println(p.x() + p.y() + InlineMath.mix(p.x(), 9));
        p.setX(10);
        System.out.println(p.x() + " " + InlineMath.scale(2.5) + " " + InlineMath.sum(1L << 40, 7));
        System.out.println(InlineMath.clamp(-4, 0, 9) + " " + InlineMath.clamp(40, 0, 9));
        System.out.println(InlineMath.choose(1) + InlineMath.choose(2) + InlineMath.choose(7));

        // The class is initialized before the method that could be inlined.
        System.out.println("before");
        System.out.println(Initialized.twice(21));
        System.out.println(Initialized.twice(4));

        // The receiver of an inlined method is still checked, at the call.
        try {
            nothing().x();
        } catch (NullPointerException e) {
            System.out.println("caught " + e.getStackTrace()[0].getMethodName());
        }
        // Methods that throw keep their frame.
        try {
            InlineMath.quotient(1, 0);
        } catch (ArithmeticException e) {
            System.out.println("caught " + e.getStackTrace()[0].getMethodName());
        }
        try {
            InlineMath.element(new int[2], 5);
        } catch (ArrayIndexOutOfBoundsException e) {
            System.out.println("caught " + e.getStackTrace()[0].getMethodName());
        }
        try {
            InlineMath.read(nothing());
        } catch (NullPointerException e) {
            System.out.println("caught " + e.getStackTrace()[0].getMethodName());
        }
        System.out.println(InlineMath.caller());
    }

    static Point nothing() {
        return null;
    }
}

final class Point {
    private int x;
    private final int y;

    Point(int x, int y) {
        this.x = x;
        this.y = y;
    }

    int x() { return x; }
    int y() { return y; }
    void setX(int value) { x = value; }
}

final class InlineMath {
    static int mix(int a, int b) { return (a ^ b) & 0xffff; }
    static double scale(double d) { return d * 4; }
    static long sum(long a, int b) { return a + b; }
    static int clamp(int value, int low, int high) { return value < low ? low : value > high ? high : value; }
    static int choose(int value) {
        switch (value) {
            case 1: return 100;
            case 2: return 20;
            default: return 3;
        }
    }
    static int quotient(int a, int b) { return a / b; }
    static int element(int[] values, int at) { return values[at]; }
    static int read(Point p) { return p.x(); }
    static String caller() { return StackWalker.getInstance().walk(s -> s.findFirst().get().getMethodName()); }
}

final class Initialized {
    static {
        System.out.println("initializing");
    }

    static int twice(int a) { return a * 2; }
}

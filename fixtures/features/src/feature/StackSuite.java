package feature;

/** Ignore `long` / `double` results (`pop2`) and shallow stack churn. */
final class StackSuite {
    static void run() {
        bump(5L);
        pair(3, 4);
        mix(1.25, 2.5);
        System.out.println("stk:long " + bump(9L));
        System.out.println("stk:int " + pair(1, 2));
        System.out.println("stk:dbl " + (int) keep(mix(0.5, 1.5)));
    }

    static long bump(long v) {
        return v + 1;
    }

    static int pair(int a, int b) {
        return a + b;
    }

    static double mix(double a, double b) {
        return a + b;
    }

    static double keep(double v) {
        return v;
    }
}
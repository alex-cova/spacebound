package shared;

/** A small dependency shared by two independent projects. */
public final class Pricing {
    private Pricing() {}

    public static int total(int unit, int count) {
        int sum = 0;
        for (int i = 0; i < count; i++) {
            sum += unit;
        }
        return sum;
    }

    public static String label(String name) {
        return "item:" + name;
    }
}

public class MathHooks {
    static void show(double d) {
        long bits = Double.doubleToRawLongBits(d);
        long exp = (bits >>> 52) & 0x7ffL;
        long frac = bits & 0xfffffffffffffL;
        if (exp == 0x7ffL && frac != 0L) {
            System.out.println("NaN");
        } else if (bits == 0x7ff0000000000000L) {
            System.out.println("inf");
        } else if (bits == 0xfff0000000000000L) {
            System.out.println("-inf");
        } else {
            System.out.println(bits);
        }
    }

    public static void main(String[] args) {
        double nan = 0.0 / 0.0;
        double pinf = 1.0 / 0.0;
        double ninf = -1.0 / 0.0;
        double[] xs = new double[] {0.0, -0.0, 1.5, -1.5, nan, pinf, ninf, 0.1};
        for (int i = 0; i < xs.length; i++) {
            show(Math.floor(xs[i]));
            show(Math.ceil(xs[i]));
            show(Math.log(xs[i]));
        }
    }
}

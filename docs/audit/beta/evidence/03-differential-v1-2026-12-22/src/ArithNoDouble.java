public class ArithNoDouble {
    public static void main(String[] args) {
        int max = Integer.MAX_VALUE;
        System.out.println("overflow=" + (max + 1));
        System.out.println("longOverflow=" + (Long.MAX_VALUE + 1));
        try {
            int z = 1 / 0;
            System.out.println("div0=" + z);
        } catch (ArithmeticException e) {
            System.out.println("div0=" + e.getClass().getName() + ":" + e.getMessage());
        }
        try {
            int z = 1 % 0;
            System.out.println("mod0=" + z);
        } catch (ArithmeticException e) {
            System.out.println("mod0=" + e.getClass().getName() + ":" + e.getMessage());
        }
        double nan = 0.0 / 0.0;
        double inf = 1.0 / 0.0;
        double ninf = -1.0 / 0.0;
        System.out.println("nan=" + nan + " isNaN=" + (nan != nan));
        System.out.println("inf=" + inf);
        System.out.println("ninf=" + ninf);
        System.out.println("nanEq=" + (nan == nan));
        float f = 1.0f / 3.0f;
        System.out.println("f=" + f);
    }
}

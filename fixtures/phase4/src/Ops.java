// Phase-4 integer subset: overflow, division, shifts, branches, loops,
// switches, static fields, cross-class calls, conversions, println.
public class Ops {
    static int counter;
    static final int FIVE = 5;

    static {
        counter = 41;
    }

    public static long max(long a, long b) {
        if (a < b) {
            return b;
        }
        return a;
    }

    public static int dense(int x) {
        switch (x) {
            case 1: return 10;
            case 2: return 20;
            case 3: return 30;
            default: return -1;
        }
    }

    public static int sparse(int x) {
        switch (x) {
            case 10: return 1;
            case 1000: return 2;
            case -5: return 3;
            default: return -1;
        }
    }

    public static void main(String[] args) {
        System.out.println(2147483647 + 1);
        System.out.println(-2147483648 / -1);
        System.out.println(-2147483648 % -1);
        System.out.println(1 << 33);
        System.out.println(1 >> 33);
        System.out.println(-8 >> 1);
        System.out.println(-8 >>> 1);
        System.out.println(1L << 65);
        System.out.println(Calc.add(40, 2));
        System.out.println(Calc.mul(1000000L, 1000000L));
        System.out.println(Calc.getBase());
        System.out.println(counter);
        counter = counter + 1;
        System.out.println(counter);
        System.out.println(FIVE);
        int sum = 0;
        for (int i = 1; i <= 10; i++) {
            sum = sum + i;
        }
        System.out.println(sum);
        int fact = 1;
        int n = 12;
        while (n > 1) {
            fact = fact * n;
            n = n - 1;
        }
        System.out.println(fact);
        System.out.println(max(3L, 9L));
        System.out.println(dense(2));
        System.out.println(sparse(1000));
        System.out.println((byte) 300);
        System.out.println((short) 70000);
        System.out.println((int) 8589934593L);
        long big = 5L;
        int small = (int) big;
        System.out.println(small + big);
        System.out.println();
    }
}

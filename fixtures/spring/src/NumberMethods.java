import java.math.BigInteger;
import java.util.*;

/** Methods of Number on boxes, on BigInteger and on a class of the program. */
public class NumberMethods {
    static double sum(Collection<? extends Number> c) {
        double d = 0;
        for (Number n : c) d += n.doubleValue();
        return d;
    }

    static class Half extends Number {
        public int intValue() {
            return 0;
        }

        public long longValue() {
            return 0;
        }

        public float floatValue() {
            return .5f;
        }

        public double doubleValue() {
            return .5;
        }

        public String toString() {
            return "1/2";
        }
    }

    static void boxes() {
        List<Number> l = List.of(5, 7L, 2.5, 1.5f, (byte) 3, (short) 4, BigInteger.TEN.pow(12));
        for (Number n : l) {
            System.out.println(
                    n
                            + " "
                            + n.intValue()
                            + " "
                            + n.longValue()
                            + " "
                            + n.doubleValue()
                            + " "
                            + n.floatValue()
                            + " "
                            + n.shortValue()
                            + " "
                            + n.byteValue()
                            + " "
                            + (n instanceof Comparable)
                            + " "
                            + n.getClass().getName()
                            + " "
                            + n.hashCode()
                            + " "
                            + n.equals(l.get(6)));
        }
        BigInteger[] b = {BigInteger.TWO, BigInteger.ONE};
        Arrays.sort(b);
        System.out.println(
                Arrays.toString(b)
                        + " "
                        + new TreeSet<>(List.of(BigInteger.TEN, BigInteger.ONE))
                        + String.format("%05d %s", 42, "x")
                        + Collections.max(List.of(BigInteger.TWO, BigInteger.TEN)));
    }

    public static void main(String[] a) {
        Number n = 5;
        System.out.println(
                n.intValue()
                        + sum(List.of(1, 2.5, 3L))
                        + sum(List.of(new Half()))
                        + " "
                        + new Half().byteValue());
        Object o = Double.NaN;
        System.out.println(
                ((Number) o).intValue()
                        + " "
                        + ((Number) (Object) 1e300).longValue()
                        + " "
                        + ((Number) (Object) 1e300).floatValue()
                        + " "
                        + ((Number) (Object) (-1.5e9f)).shortValue());
        boxes();
        try {
            ((Number) (Object) "x").intValue();
        } catch (ClassCastException e) {
            System.out.println("cce");
        }
    }
}

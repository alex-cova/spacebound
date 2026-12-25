import java.math.BigInteger;

public class BigIntegers {
    public static void main(String[] a) {
        BigInteger x = BigInteger.valueOf(1234567890123L);
        System.out.println(x.multiply(x).add(BigInteger.TEN));
        System.out.println(
                x.pow(7).toString(16)
                        + " "
                        + x.pow(9).mod(BigInteger.valueOf(97))
                        + " "
                        + new BigInteger("-99999999999999999999999").negate().longValue()
                        + " "
                        + x.compareTo(BigInteger.ONE)
                        + " "
                        + x.hashCode()
                        + x.equals(x.negate()));
        BigInteger h = x.pow(300), k = x.pow(301).add(BigInteger.TWO);
        System.out.println(
                h.multiply(k).hashCode()
                        + " "
                        + h.multiply(h).hashCode()
                        + " "
                        + k.divide(x).equals(h)
                        + " "
                        + h.toString().length()
                        + " "
                        + k.gcd(h)
                        + " "
                        + x.modPow(x, BigInteger.valueOf(1000003))
                        + " "
                        + 7
                        + " "
                        + h.sqrt().bitLength()
                        + " "
                        + x.shiftLeft(70).and(k).bitCount()
                        + " "
                        + java.util.Arrays.toString(x.toByteArray()));
        try {
            x.divide(BigInteger.ZERO);
        } catch (ArithmeticException e) {
            System.out.println(e.getMessage());
        }
        try {
            new BigInteger("12x");
        } catch (NumberFormatException e) {
            System.out.println(e.getMessage());
        }
        try {
            h.longValueExact();
        } catch (ArithmeticException e) {
            System.out.println(e.getMessage());
        }
    }
}

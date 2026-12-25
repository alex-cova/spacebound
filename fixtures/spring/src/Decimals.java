import java.math.*;
import java.util.*;

/** Decimal arithmetic, rounding and text. */
public class Decimals {
    public static void main(String[] args) {
        BigDecimal a = new BigDecimal("1234.5678");
        BigDecimal b = BigDecimal.valueOf(3.25);
        System.out.println(a.add(b) + " " + a.subtract(b) + " " + a.multiply(b) + " " + a.negate());
        System.out.println(
                a.divide(b, 10, RoundingMode.HALF_UP) + " " + a.divide(b, MathContext.DECIMAL64));
        try {
            BigDecimal.ONE.divide(BigDecimal.valueOf(3));
        } catch (ArithmeticException e) {
            System.out.println(e.getMessage());
        }
        for (RoundingMode mode : RoundingMode.values()) {
            try {
                System.out.print(mode + "=" + new BigDecimal("-2.5").setScale(0, mode) + " ");
            } catch (ArithmeticException e) {
                System.out.print(e.getMessage() + " ");
            }
        }
        System.out.println();
        System.out.println(
                new BigDecimal("1E+30")
                        + " "
                        + new BigDecimal("1E+30").toPlainString()
                        + " "
                        + new BigDecimal("0.00000001234")
                        + " "
                        + new BigDecimal("123456E3").toEngineeringString());
        System.out.println(
                new BigDecimal(0.1)
                        + " "
                        + new BigDecimal("2.50").stripTrailingZeros()
                        + " "
                        + new BigDecimal("2.50").equals(new BigDecimal("2.5"))
                        + " "
                        + new BigDecimal("2.50").compareTo(new BigDecimal("2.5"))
                        + " "
                        + a.hashCode());
        BigDecimal big = new BigDecimal("123456789012345678901234567890.123456789");
        System.out.println(
                big.multiply(big).round(new MathContext(20))
                        + " "
                        + big.toBigInteger()
                        + " "
                        + big.doubleValue()
                        + " "
                        + big.intValue()
                        + " "
                        + big.longValue()
                        + " "
                        + big.floatValue());
        System.out.println(
                big.pow(3).precision()
                        + " "
                        + big.scale()
                        + " "
                        + big.unscaledValue()
                        + " "
                        + a.remainder(b)
                        + " "
                        + a.sqrt(new MathContext(12))
                        + " "
                        + a.max(b)
                        + " "
                        + a.signum());
        try {
            a.intValueExact();
        } catch (ArithmeticException e) {
            System.out.println(e.getMessage());
        }
        try {
            new BigDecimal("1.2.3");
        } catch (NumberFormatException e) {
            System.out.println(e.getMessage());
        }
        System.out.println(
                new TreeSet<>(List.of(a, b, BigDecimal.TEN)) + " " + MathContext.DECIMAL32);
        System.out.println(
                String.format(
                        Locale.GERMANY,
                        "%,.3f|%e|%g|%+d|%08d|%(,.1f",
                        a,
                        a,
                        big,
                        BigInteger.TWO,
                        BigInteger.TEN,
                        a.negate()));
        System.out.println(
                String.format(
                        "%.2f|%10.1f|%s|%,d|%x", a, b, a, big.toBigInteger(), BigInteger.TEN));
        Number n = a;
        System.out.println(n.intValue() + " " + n.doubleValue());
    }
}

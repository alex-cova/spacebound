import java.util.*;
import java.util.function.*;
import java.util.stream.*;

/** Methods of text, characters and numbers that the runtime has in Java. */
public class EverydayMethods {
    static void print(Object o) {
        System.out.println(o);
    }

    static void attempt(Supplier<Object> s) {
        try {
            print(s.get());
        } catch (Throwable e) {
            print(e);
        }
    }

    static <T> String all(T[] v, Function<T, Object> f) {
        StringBuilder b = new StringBuilder();
        for (T x : v) {
            Object o;
            try {
                o = f.apply(x);
            } catch (Throwable e) {
                o = e;
            }
            b.append(o).append(' ');
        }
        return b.toString();
    }

    static String nul() {
        return null;
    }

    public static void main(String[] a) {
        String s = "one\ntwo\r\n\rthree\n";
        print(s.lines().toList());
        print("".lines().count() + " "
                + "\n\n".lines().toList() + " "
                + "x".lines().toList() + s.lines().map(String::length).toList());
        String u = "a\u00e9\u20ac\ud83d\ude00z";
        print(u.chars().boxed().toList() + " " + u.codePoints().boxed().toList() + " "
                + u.codePoints().count() + " " + u.chars().filter(Character::isLetter).count());
        print("hello".chars()
                        .mapToObj(c -> (char) c)
                        .collect(Collectors.groupingBy(c -> c, TreeMap::new, Collectors.counting())));
        StringBuilder sb = new StringBuilder("abc");
        IntStream late = sb.chars();
        sb.append('d');
        print(late.sum() + " " + sb.isEmpty() + " " + new StringBuilder().isEmpty() + " "
                + sb.codePoints().max());
        CharSequence cs = u;
        print(cs.chars().sum() + " " + CharSequence.compare("abc", "abd") + " "
                + CharSequence.compare("ab", new StringBuilder("ab")) + " " + cs.isEmpty());
        print(new String(new int[] {65, 0x1F600, 66, 67}, 1, 2));
        attempt(() -> new String(new int[] {1}, 0, 2));
        attempt(() -> new String(new int[] {-5}, 0, 1));
        print(String.join("-", List.of("a", "b")) + String.join(",", new TreeSet<>(List.of("z", "y"))));
        attempt(() -> String.join(",", (List<String>) null));
        attempt(() -> nul().lines());
        attempt(() -> nul().chars());
        byte[] by = new byte[5];
        "hello".getBytes(1, 4, by, 1);
        print(Arrays.toString(by));
        attempt(() -> {
            "hello".getBytes(3, 2, by, 0);
            return 1;
        });
        attempt(() -> {
            "hello".getBytes(0, 5, by, 1);
            return 1;
        });
        attempt(() -> {
            "hello".getBytes(-1, 5, by, 1);
            return 1;
        });
        Double[] d = {
                0.0, -0.0, 1.5, -2.75, Double.NaN, Double.POSITIVE_INFINITY, 1e300, Double.MIN_VALUE, 3e9};
        print(all(d,
                x
                -> x.isNaN() + "/" + x.isInfinite() + "/" + x.intValue() + "/" + x.longValue() + "/"
                        + x.floatValue() + "/" + x.shortValue() + "/" + x.byteValue() + "/" + x.compareTo(1.0)
                        + "/" + Double.hashCode(x) + "/" + Double.max(x, 0.0) + "/" + Double.min(x, 0.0)
                        + "/" + Double.sum(x, 1)));
        print(all(d,
                x
                -> Math.expm1(x) + "/" + Math.log1p(x) + "/" + StrictMath.expm1(x / 7) + "/"
                        + StrictMath.log1p(x * x)));
        Float[] f = {0f, -0f, 1.5f, -2.75f, Float.NaN, Float.NEGATIVE_INFINITY, 1e-40f, 65504f, 65520f,
                65519.9f, 1e-7f, 6e-8f, 2.98e-8f, -0.1f, 3.14159f, 2048.5f, 2049.5f, 1e-5f, 6.1e-5f};
        print(all(f,
                x
                -> x.isNaN() + "/" + x.isInfinite() + "/" + x.intValue() + "/" + x.doubleValue() + "/"
                        + Float.toHexString(x) + "/" + Float.floatToFloat16(x) + "/"
                        + Float.float16ToFloat(Float.floatToFloat16(x)) + "/" + Float.hashCode(x) + "/"
                        + x.compareTo(1f) + "/" + x.longValue() + "/" + Float.sum(x, 1) + Float.max(x, 1)
                        + Float.min(x, 1)));
        long h = 0;
        for (int i = 0; i < 65536; i++) {
            float v = Float.float16ToFloat((short) i);
            h = h * 31 + Float.floatToRawIntBits(v);
            h = h * 31 + Float.floatToFloat16(v);
        }
        print(h);
        h = 0;
        Random q = new Random(5);
        for (int i = 0; i < 200000; i++) {
            float v = Float.intBitsToFloat(i % 2 == 0 ? q.nextInt() : (0x33000000 + q.nextInt(0x15000000)));
            h = h * 31 + Float.floatToFloat16(v);
            if (i < 30000)
                h = h * 31 + Float.toHexString(v).hashCode();
        }
        print(h);
        Integer[] n = {0, 1, -1, 255, Integer.MIN_VALUE, Integer.MAX_VALUE, 123456789};
        print(all(n, x -> Integer.compress(x, 0x0FF0F00F) + "/" + Integer.expand(x, 0xF0F0F0F0)));
        Long[] l = {0L, 1L, -1L, 1L << 40, Long.MIN_VALUE, 123456789012L};
        print(all(l,
                x
                -> x.byteValue() + "/" + x.shortValue() + "/" + x.intValue() + "/" + x.floatValue() + "/"
                        + x.doubleValue() + "/" + x.toString() + "/" + x.compareTo(5L) + "/"
                        + Long.compress(x, 0x0FF0F00F0FF0F00FL) + "/" + Long.expand(x, 0xF0F0F0F0F0F0F0F0L)));
        Byte b = (byte) -3;
        Short sh = (short) -300;
        print(b.longValue() + " " + b.shortValue() + " " + b.doubleValue() + " " + b.floatValue() + " "
                + b.compareTo((byte) 4) + " " + Byte.compareUnsigned(b, (byte) 4) + " "
                + Byte.toUnsignedLong(b) + " " + Byte.hashCode(b) + " " + Byte.parseByte("7f", 16)
                + Byte.valueOf("-11", 2));
        print(sh.byteValue() + " " + sh.longValue() + " " + sh.doubleValue() + " " + sh.floatValue() + " "
                + sh.compareTo((short) 4) + " " + Short.compareUnsigned(sh, (short) 4) + " "
                + Short.toUnsignedLong(sh) + " " + Short.reverseBytes((short) 0x1234) + " "
                + Short.parseShort("-7f", 16) + Short.hashCode(sh));
        attempt(() -> Byte.parseByte("300", 10));
        attempt(() -> Short.valueOf("8000", 16));
        attempt(() -> Byte.parseByte("zz", 10));
        print(Integer.parseUnsignedInt("xx4294967295", 2, 12, 10) + " "
                + Long.parseUnsignedLong("18446744073709551615", 0, 20, 10));
        attempt(() -> Integer.parseUnsignedInt("abc", 2, 9, 10));
        System.setProperty("num", "0x1F");
        System.setProperty("bad", "q");
        print(Integer.getInteger("num", (Integer) 4) + " " + Integer.getInteger("bad", (Integer) 4) + " "
                + Long.getLong("num") + " " + Long.getLong("no") + " " + Long.getLong("no", 7L) + " "
                + Long.getLong("bad", Long.valueOf(8)));
        Function<Double, Boolean> nan = x -> x.isNaN();
        BinaryOperator<Double> mx = Double::max;
        print(nan.apply(Double.NaN) + " " + mx.apply(1.0, 2.0)
                + Stream.of(1.0, Double.NaN).filter(x -> x.isNaN()).count() + " "
                + Stream.of(3L, 4L).mapToInt(Long::intValue).sum()
                + Stream.of(1L).map(x -> x.toString()).toList());
        Double none = null;
        attempt(() -> none.isNaN());
        Long nl = null;
        attempt(() -> nl.intValue());
        StringBuilder c = new StringBuilder();
        long hc = 0;
        int[] cps = IntStream
                            .concat(IntStream.range(0, 0x3000),
                                    IntStream.of(0x4E00, 0x9FFF, 0xAC00, 0xD800, 0xDC00, 0xFB1D, 0xFE00,
                                            0x10000, 0x1D7CE, 0x1F600, 0x1F1E6, 0x1F3FB, 0x20000, 0x2F800,
                                            0x30000, 0xE0001, 0xF0000, 0x10FFFF, 0x10D0))
                            .toArray();
        for (int x : cps) {
            hc = hc * 31 + (Character.isEmoji(x) ? 1 : 0) + (Character.isEmojiPresentation(x) ? 2 : 0)
                    + (Character.isEmojiModifier(x) ? 4 : 0) + (Character.isEmojiModifierBase(x) ? 8 : 0)
                    + (Character.isEmojiComponent(x) ? 16 : 0)
                    + (Character.isExtendedPictographic(x) ? 32 : 0)
                    + (Character.isIdentifierIgnorable(x) ? 64 : 0) + (Character.isMirrored(x) ? 128 : 0)
                    + (Character.isUnicodeIdentifierStart(x) ? 256 : 0)
                    + (Character.isUnicodeIdentifierPart(x) ? 512 : 0)
                    + (Character.isIdeographic(x) ? 1024 : 0) + (Character.isAlphabetic(x) ? 2048 : 0)
                    + (Character.isLetterOrDigit(x) ? 4096 : 0) + (Character.isTitleCase(x) ? 8192 : 0)
                    + (Character.isSpaceChar(x) ? 16384 : 0);
            hc = hc * 31 + Character.getDirectionality(x);
            hc = hc * 31 + Character.getNumericValue(x);
            if (x % 256 == 0)
                c.append(hc).append(' ');
        }
        print(c);
        print(hc);
        char[] cu = u.toCharArray();
        print(Character.codePointAt(cu, 3) + " " + Character.codePointAt(cu, 3, 4) + " "
                + Character.codePointAt(u, 3) + " " + Character.codePointBefore(cu, 5) + " "
                + Character.codePointBefore(cu, 5, 4) + " " + Character.codePointBefore(u, 5) + " "
                + Character.codePointCount(cu, 0, 6) + " " + Character.codePointCount(u, 1, 6) + " "
                + Character.offsetByCodePoints(cu, 0, 6, 1, 3) + " " + Character.offsetByCodePoints(u, 6, -2)
                + " " + Character.isSurrogatePair(cu[3], cu[4]));
        char[] o = new char[4];
        print(Character.toChars(0x1F600, o, 1) + " " + Character.toChars('q', o, 0) + " " + (int) o[0] + ","
                + (int) o[1] + "," + (int) o[2]);
        attempt(() -> Character.toChars(0x110000, o, 0));
        attempt(() -> Character.codePointAt(cu, 9, 3));
        print((int) Character.reverseBytes('A') + " " + Character.valueOf('a').compareTo('c')
                + Character.isSpace('\t') + Character.isJavaLetter('$'));
        print(Optional.of(5).stream().count() + " " + Optional.empty().stream().count() + " "
                + Stream.of(Optional.of(1), Optional.<Integer>empty()).flatMap(Optional::stream).toList());
        print(StrictMath.nextUp(1f) + " " + StrictMath.nextAfter(1f, 0.0) + " " + StrictMath.scalb(1.5f, 3)
                + " " + StrictMath.getExponent(9f) + " " + StrictMath.unsignedMultiplyHigh(-1L, 3L) + " "
                + StrictMath.floorDivExact(-7L, 2L) + StrictMath.ceilDivExact(7L, 2L));
        double rr = Math.random();
        print(rr >= 0 && rr < 1);
        print(OptionalDouble.of(2.5).hashCode() + " " + OptionalDouble.of(2.5) + " " + OptionalLong.of(3));
    }
}

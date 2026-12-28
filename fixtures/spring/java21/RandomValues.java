import java.util.*;
import java.util.function.*;

/**
 * Random calls of the classes that the runtime has in C. It prints one line for each group of them, and all answers with
 * the argument "all". <code>Math.sin</code> and others of the machine's own functions can differ in the last place.
 */
public class RandomValues {
    static boolean all;
    static long hash;
    static String group;
    static void put(Object o) {
        String s = String.valueOf(o);
        hash = hash * 31 + s.hashCode();
        if (all) {
            var b = new StringBuilder(group).append(' ');
            for (char c : s.toCharArray()) if (c < 32 || c > 126) b.append(String.format("\\u%04x", (int) c));
            else b.append(c);
            System.out.println(b);
        }
    }
    static void group(String name, Consumer<Random> body, int n) {
        group = name;
        hash = 0;
        for (int i = 0; i < n; i++) {
            var r = new Random(i * 7919L + name.hashCode());
            try {
                body.accept(r);
            } catch (RuntimeException e) {
                put(e.getClass().getName() + ": " + e.getMessage());
            }
        }
        if (!all) System.out.println(name + " " + Long.toHexString(hash));
    }
    static final String UNITS = "abcXYZ 019.-+\t\n\u00e9\u00df\u0130\u0131\u01c5\u03a3\u03c2\u0301\u2003\u0660\uff21\ud83d\ude00\ufb01e\u1e9e\0";
    static String text(Random r, int max) {
        int n = r.nextInt(max + 1);
        var b = new char[n];
        boolean plain = r.nextInt(3) == 0;
        for (int i = 0; i < n; i++) b[i] = UNITS.charAt(r.nextInt(plain ? 13 : UNITS.length()));
        return new String(b);
    }
    static double real(Random r) {
        return switch (r.nextInt(8)) {
            case 0 -> Double.longBitsToDouble(r.nextLong());
            case 1 -> r.nextInt(2000) / 100.0;
            case 2 -> r.nextDouble();
            case 3 -> r.nextLong();
            case 4 -> Math.scalb(1.0, r.nextInt(2100) - 1075);
            case 5 -> r.nextGaussian() * 1e3;
            case 6 -> new double[] {0.0, -0.0, Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY,
                    Double.MIN_VALUE, Double.MAX_VALUE, Double.MIN_NORMAL, 1e7, 1e-3, 9999999.999999998,
                    2e23}[r.nextInt(12)];
            default -> r.nextInt();
        };
    }
    /** An index, sometimes outside of the text. */
    static int near(Random r, int n) {
        return r.nextInt(n + 4) - 2;
    }
    static void tried(Supplier<Object> call) {
        try {
            put(call.get());
        } catch (RuntimeException e) {
            put(e.getClass().getName() + ": " + e.getMessage());
        }
    }

    public static void main(String[] args) {
        all = args.length > 0 && args[0].equals("all");
        int n = 2000;
        group("double", r -> {
            double d = real(r);
            put(d);
            put((float) d);
            put(Double.toHexString(d));
            put(Float.toHexString((float) d));
            put((int) d + " " + (long) d + " " + (short) d + " " + (char) (int) d);
            put(Double.hashCode(d) + " " + Double.compare(d, real(r)) + " " + Double.valueOf(d).equals(real(r)));
        }, n);
        group("parse", r -> {
            var b = new StringBuilder();
            int k = 1 + r.nextInt(8);
            for (int i = 0; i < k; i++) b.append("0123456789012345678.eE-+xXpPfFdD NaInfity_".charAt(r.nextInt(r.nextInt(3) == 0 ? 42 : 21)));
            String s = b.toString();
            tried(() -> Double.parseDouble(s));
            tried(() -> Float.parseFloat(s));
            tried(() -> Integer.parseInt(s));
            tried(() -> Long.parseLong(s, 2 + r.nextInt(36)));
            tried(() -> Integer.decode(s));
            tried(() -> Long.parseUnsignedLong(s));
            tried(() -> Short.parseShort(s));
            tried(() -> Byte.valueOf(s, 16));
        }, n);
        group("roundtrip", r -> {
            double d = real(r);
            var s = Double.toString(d);
            put(Double.doubleToLongBits(Double.parseDouble(s)));
            put(Float.floatToIntBits(Float.parseFloat(s)));
            var big = new java.math.BigDecimal(r.nextLong()).scaleByPowerOfTen(r.nextInt(640) - 330).toString();
            put(Double.parseDouble(big));
            put(Float.parseFloat(big));
            tried(() -> Double.parseDouble(Double.toHexString(d)));
        }, n);
        group("math", r -> {
            double a = real(r), b = real(r);
            put(Math.atan2(a, b));
            put(Math.cbrt(a));
            put(Math.hypot(a, b));
            put(Math.sinh(a));
            put(Math.tanh(a));
            put(Math.expm1(a));
            put(Math.log1p(a));
            put(Math.asin(a));
            put(Math.acos(a));
        }, n);
        group("angles", r -> {
            double a = real(r);
            put(Math.toRadians(a) + " " + Math.toDegrees(a) + " " + Math.atan(a) + " " + Math.cosh(a) + " "
                    + Math.abs((float) a) + " " + Math.abs((long) a));
            tried(() -> Math.absExact((int) a) + " " + Math.negateExact((long) a));
            put(Math.clamp((long) a, -5, 5) + " " + Math.clamp(a, -1.5, 1.5) + " " + Math.fma((float) a, 3f, 1f)
                    + " " + StrictMath.sin(a) + " " + StrictMath.pow(a, 1.5) + " " + StrictMath.log10(a) + " "
                    + StrictMath.exp(a) + " " + StrictMath.tan(a) + " " + StrictMath.log(a) + " " + StrictMath.cos(a));
        }, n);
        group("rounding", r -> {
            double a = real(r), b = real(r);
            put(Math.rint(a));
            put(Math.round(a));
            put(Math.round((float) a));
            put(Math.floor(a) + " " + Math.ceil(a));
            put(Math.IEEEremainder(a, b));
            put(a % b);
            put((float) a % (float) b);
            put(Math.sqrt(a));
            put(Math.ulp(a));
            put(Math.nextUp(a) + " " + Math.nextAfter(a, b));
            put(Math.min(a, b) + " " + Math.max(a, b));
            put(Math.fma(a, b, a));
            put(Math.scalb(a, r.nextInt(200) - 100));
            put(Math.getExponent(a));
            put(Math.copySign(a, b) + " " + Math.signum(a));
        }, n);
        group("integers", r -> {
            int a = r.nextInt() >> r.nextInt(32), b = r.nextInt() >> r.nextInt(32);
            long c = r.nextLong() >> r.nextInt(64), d = r.nextLong() >> r.nextInt(64);
            put(Integer.toString(a, 2 + r.nextInt(35)) + Integer.toHexString(a) + Integer.toOctalString(a)
                    + Integer.toUnsignedString(a));
            put(Long.toString(c, 2 + r.nextInt(35)) + Long.toBinaryString(c) + Long.toUnsignedString(c, 36));
            put(Integer.reverse(a) + " " + Integer.bitCount(a) + " " + Integer.highestOneBit(a) + " "
                    + Integer.numberOfTrailingZeros(a) + " " + Integer.rotateLeft(a, b) + " " + Integer.compress(a,
                    b) + " " + Integer.expand(a, b));
            put(Long.reverseBytes(c) + " " + Long.bitCount(c) + " " + Long.numberOfLeadingZeros(c) + " "
                    + Long.compareUnsigned(c, d) + " " + Long.compress(c, d) + " " + Long.expand(c, d));
            tried(() -> a / b + " " + a % b + " " + c / d + " " + c % d);
            tried(() -> Math.floorMod(a, b) + " " + Math.floorDiv(c, d) + " " + Math.ceilDiv(a, b));
            tried(() -> Math.addExact(a, b));
            tried(() -> Math.multiplyExact(c, d));
            tried(() -> Math.toIntExact(c));
            put(Math.multiplyHigh(c, d) + " " + Math.unsignedMultiplyHigh(c, d));
            tried(() -> Long.divideUnsigned(c, d) + " " + Long.remainderUnsigned(c, d));
        }, n);
        group("characters", r -> {
            for (int i = 0; i < 100; i++) {
                int c = r.nextInt(r.nextInt(3) == 0 ? 0x110000 : 0x3000);
                put(Character.getType(c) + " " + Character.isLetter(c) + Character.isDigit(c)
                        + Character.isLetterOrDigit(c) + Character.isAlphabetic(c) + Character.isWhitespace(c)
                        + Character.isSpaceChar(c) + Character.isUpperCase(c) + Character.isLowerCase(c)
                        + Character.isTitleCase(c) + Character.isMirrored(c) + Character.isIdeographic(c)
                        + Character.isIdentifierIgnorable(c) + Character.isJavaIdentifierStart(c)
                        + Character.isUnicodeIdentifierPart(c) + Character.isISOControl(c) + " "
                        + Character.toUpperCase(c) + " " + Character.toLowerCase(c) + " " + Character.toTitleCase(c)
                        + " " + Character.getNumericValue(c) + " " + Character.digit(c, 36) + " "
                        + Character.getDirectionality(c));
            }
        }, 200);
        group("strings", r -> {
            String s = text(r, 12), t = text(r, 3), u = text(r, 4);
            int i = near(r, s.length()), j = near(r, s.length());
            put(s.toUpperCase(Locale.ROOT));
            put(s.toLowerCase(Locale.ROOT));
            put(s.trim() + "|" + s.strip() + "|" + s.stripLeading() + "|" + s.stripTrailing() + "|" + s.isBlank());
            put(s.indexOf(t) + " " + s.lastIndexOf(t) + " " + s.indexOf(t, i) + " " + s.lastIndexOf(t, i) + " "
                    + s.contains(t) + s.startsWith(t) + s.endsWith(t) + s.startsWith(t, i));
            put(s.replace(t, u));
            put(s.replace('a', 'q'));
            tried(() -> s.substring(i, j));
            tried(() -> s.substring(i));
            tried(() -> s.charAt(i));
            tried(() -> s.codePointAt(i));
            tried(() -> s.codePointBefore(i));
            tried(() -> s.codePointCount(i, j));
            tried(() -> s.offsetByCodePoints(i, j));
            put(s.compareTo(t) + " " + s.compareToIgnoreCase(t) + " "
                    + s.equalsIgnoreCase(s.toUpperCase(Locale.ROOT)) + " " + s.hashCode());
            put(s.regionMatches(true, i, u, 0, j));
            put(Arrays.toString(s.getBytes(java.nio.charset.StandardCharsets.UTF_8))
                    + Arrays.hashCode(s.getBytes(java.nio.charset.StandardCharsets.UTF_16))
                    + Arrays.toString(s.getBytes(java.nio.charset.StandardCharsets.ISO_8859_1)));
            put(s.lines().toList());
            tried(() -> s.repeat(i));
            put(s.indent(i));
            put(s.stripIndent());
            tried(() -> s.replace("\u0301", "\\" + "n").translateEscapes());
            put(s.codePoints().sum() + " " + s.chars().sum());
            tried(() -> s.subSequence(i, j));
            put(String.join(t, s, u));
        }, n);
        group("builders", r -> {
            var b = new StringBuilder(text(r, 8));
            for (int k = 0; k < 12; k++) {
                int i = near(r, b.length()), j = near(r, b.length());
                String t = text(r, 4);
                int what = r.nextInt(18);
                tried(() -> {
                    switch (what) {
                        case 0 -> b.append(t);
                        case 1 -> b.insert(i, t);
                        case 2 -> b.delete(i, j);
                        case 3 -> b.deleteCharAt(i);
                        case 4 -> b.replace(i, j, t);
                        case 5 -> b.reverse();
                        case 6 -> b.setLength(i);
                        case 7 -> b.setCharAt(i, '\u03a3');
                        case 8 -> b.append(t, i, j);
                        case 9 -> b.append(real(r)).append(r.nextInt()).append(r.nextLong()).append((float) real(r));
                        case 10 -> b.appendCodePoint(r.nextInt(0x110000));
                        case 11 -> b.insert(i, r.nextInt());
                        case 12 -> b.append((Object) null).append(true).append('x');
                        case 13 -> b.insert(i, t.toCharArray());
                        case 14 -> {
                            return b.indexOf(t, i) + " " + b.lastIndexOf(t, i);
                        }
                        case 15 -> {
                            return b.substring(i, j);
                        }
                        case 16 -> {
                            return b.charAt(i);
                        }
                        default -> {
                            return b.codePointCount(i, j) + " " + b.compareTo(new StringBuilder(t));
                        }
                    }
                    return b.toString() + b.length();
                });
            }
        }, n);
        group("decode", r -> {
            var b = new byte[r.nextInt(12)];
            r.nextBytes(b);
            for (int i = 0; i < b.length; i++) if (r.nextInt(3) > 0) b[i] = (byte) new int[] {'a', 0xc3, 0xa9, 0xe2,
                    0x82, 0xac, 0xf0, 0x9f, 0x98, 0x80, 0xed, 0xa0, 0xc0, 0xf4, 0x90, 0xef, 0xbb, 0xbf}[r.nextInt(18)];
            for (var c : List.of(java.nio.charset.StandardCharsets.UTF_8, java.nio.charset.StandardCharsets.UTF_16,
                    java.nio.charset.StandardCharsets.UTF_16LE, java.nio.charset.StandardCharsets.ISO_8859_1,
                    java.nio.charset.StandardCharsets.US_ASCII)) put(new String(b, c));
        }, n);
        group("format", r -> {
            double d = real(r);
            int i = r.nextInt();
            String f = "%" + new String[] {"", "-", "+", " ", "0", ",", "(", "#"}[r.nextInt(8)] + (r.nextInt(2) == 0
                    ? "" : 1 + r.nextInt(20)) + (r.nextInt(2) == 0 ? "" : "." + r.nextInt(12))
                    + "efgasdxXobBcChHEG%n".charAt(r.nextInt(18));
            tried(() -> String.format(Locale.ROOT, f, d));
            tried(() -> String.format(Locale.US, f, i));
        }, n);
    }
}

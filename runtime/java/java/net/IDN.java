package java.net;

/**
 * Names of hosts in other scripts. The JDK's class needs tables for all of
 * Unicode; this one reads encoded names and leaves ASCII as it is, and has no
 * support to encode a name.
 */
public final class IDN {
    public static final int ALLOW_UNASSIGNED = 0x01;
    public static final int USE_STD3_ASCII_RULES = 0x02;

    private IDN() {}

    public static String toASCII(String input, int flag) {
        return convert(input, flag, true);
    }

    public static String toASCII(String input) {
        return toASCII(input, 0);
    }

    public static String toUnicode(String input, int flag) {
        return convert(input, flag, false);
    }

    public static String toUnicode(String input) {
        return toUnicode(input, 0);
    }

    private static String convert(String input, int flag, boolean toASCII) {
        if (input.length() == 1 && isDot(input.charAt(0))) return ".";
        StringBuilder result = new StringBuilder();
        int start = 0;
        while (start < input.length()) {
            int end = start;
            while (end < input.length() && !isDot(input.charAt(end))) end++;
            String label = input.substring(start, end);
            result.append(toASCII ? encoded(label, flag) : decoded(label));
            if (end < input.length()) result.append('.');
            start = end + 1;
        }
        return result.toString();
    }

    private static boolean isDot(char c) {
        return c == '.' || c == '\u3002' || c == '\uFF0E' || c == '\uFF61';
    }

    private static String encoded(String label, int flag) {
        if (label.isEmpty()) throw new IllegalArgumentException("Empty label is not a legal name");
        for (int i = 0; i < label.length(); i++) {
            char c = label.charAt(i);
            if (c > 0x7F) {
                throw new UnsupportedOperationException("Spacebound does not encode the name of a host: " + label);
            }
            boolean isPlain = c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '-';
            if ((flag & USE_STD3_ASCII_RULES) != 0 && !isPlain) {
                throw new IllegalArgumentException("Contains non-LDH ASCII characters");
            }
        }
        if ((flag & USE_STD3_ASCII_RULES) != 0 && (label.startsWith("-") || label.endsWith("-"))) {
            throw new IllegalArgumentException("Has leading or trailing hyphen");
        }
        if (label.length() > 63) throw new IllegalArgumentException("The label in the input is too long");
        return label;
    }

    /** The label itself if it is not an encoded one. */
    private static String decoded(String label) {
        if (!label.regionMatches(true, 0, "xn--", 0, 4)) return label;
        StringBuilder result = new StringBuilder();
        int next = label.lastIndexOf('-') + 1;
        // Without a dash after the prefix, there are no plain characters.
        if (next > 4) result.append(label, 4, next - 1);
        int code = 128;
        int position = 0;
        int bias = 72;
        boolean isFirst = true;
        while (next < label.length()) {
            int before = position;
            long weight = 1;
            long sum = position;
            for (int k = 36; ; k += 36) {
                if (next == label.length()) return label;
                int digit = Character.digit(label.charAt(next), 36);
                if (digit < 0 || label.charAt(next) > 0x7F) return label;
                next++;
                // a to z come before 0 to 9.
                digit = digit < 10 ? digit + 26 : digit - 10;
                sum += digit * weight;
                if (sum > Integer.MAX_VALUE) return label;
                int threshold = Math.max(1, Math.min(26, k - bias));
                if (digit < threshold) break;
                weight *= 36 - threshold;
            }
            int count = result.codePointCount(0, result.length()) + 1;
            int delta = (int) sum - before;
            delta = isFirst ? delta / 700 : delta / 2;
            isFirst = false;
            delta += delta / count;
            int steps = 0;
            for (; delta > 455; steps += 36) delta /= 35;
            bias = steps + 36 * delta / (delta + 38);
            code += (int) (sum / count);
            position = (int) (sum % count);
            if (code < 128 || code > Character.MAX_CODE_POINT || !isAllowed(code)) return label;
            result.insert(result.offsetByCodePoints(0, position), Character.toChars(code));
            position++;
        }
        return result.length() == 0 ? label : result.toString();
    }

    /** Whether an encoded name may have the character. */
    private static boolean isAllowed(int code) {
        switch (Character.getType(code)) {
            case Character.UNASSIGNED: case Character.CONTROL: case Character.FORMAT: case Character.PRIVATE_USE:
            case Character.SURROGATE: case Character.SPACE_SEPARATOR: case Character.LINE_SEPARATOR:
            case Character.PARAGRAPH_SEPARATOR:
                return false;
            default:
                return Character.toLowerCase(code) == code;
        }
    }
}

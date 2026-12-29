// String methods: equality/intern, compareTo, case mapping (incl. special cases),
// substring/charAt exceptions and messages, indexOf variants, split with regex and
// limits, replace/replaceAll with groups, strip/trim/isBlank, repeat, chars and
// codePoints with surrogates, String.valueOf(char[]), getBytes/new String with
// charsets, format with common specifiers, text blocks, and Character helpers.
import java.nio.charset.StandardCharsets;
import java.util.*;

public class Strings1 {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    interface Action { Object run() throws Throwable; }
    static void t(String label, Action a) {
        try { p(label, a.run()); } catch (Throwable e) { p(label, e.toString()); }
    }

    public static void main(String[] args) {
        String a = "hello", b = new String("hello"), c = b.intern();
        p("identity", (a == b) + " " + (a == c) + " " + a.equals(b) + " " + (new String("x").intern() == "x") + " " + ("hel" + "lo" == a));
        p("compareTo", "apple".compareTo("banana") + " " + "b".compareTo("a") + " " + "abc".compareTo("ab") + " " + "".compareTo("a") + " " + "A".compareTo("a") + " " + "é".compareTo("e") + " " + "a".compareToIgnoreCase("B") + " " + "\uD83D\uDE00".compareTo("\uFFFF"));
        p("equalsIgnoreCase", "HeLLo".equalsIgnoreCase("hello") + " " + "ß".equalsIgnoreCase("SS") + " " + "\u0130".equalsIgnoreCase("i") + " " + "Σ".equalsIgnoreCase("ς"));
        p("case", "Hello World".toUpperCase() + " " + "ÀÉÎ".toLowerCase() + " " + "straße".toUpperCase() + " " + "ﬁ".toUpperCase() + " " + "İstanbul".toLowerCase().length() + " " + "ΟΔΟΣ".toLowerCase() + " " + "ǅ".toUpperCase() + "ǅ".toLowerCase() + " " + Character.toTitleCase('ǆ'));
        p("case Locale.ROOT", "TITLE".toLowerCase(Locale.ROOT) + " " + "title".toUpperCase(Locale.ENGLISH));
        t("substring ok", () -> "abcdef".substring(2) + " " + "abcdef".substring(1, 3) + " [" + "abc".substring(3) + "]");
        t("substring bad begin", () -> "abc".substring(4));
        t("substring bad range", () -> "abc".substring(2, 1));
        t("substring negative", () -> "abc".substring(-1, 2));
        t("charAt bad", () -> "abc".charAt(3));
        t("charAt negative", () -> "abc".charAt(-1));
        t("codePointAt bad", () -> "abc".codePointAt(5));
        t("subSequence bad", () -> "abc".subSequence(1, 5));
        t("getChars bad", () -> { char[] dst = new char[2]; "abc".getChars(0, 3, dst, 0); return "ok"; });
        t("new String bad offset", () -> new String(new char[3], 2, 5));
        t("repeat negative", () -> "ab".repeat(-1));
        p("indexOf", "abcabc".indexOf('c') + " " + "abcabc".indexOf("ca") + " " + "abcabc".indexOf('a', 1) + " " + "abcabc".lastIndexOf("abc") + " " + "abcabc".lastIndexOf('b', 3) + " " + "abc".indexOf("") + " " + "abc".indexOf("", 10) + " " + "abc".lastIndexOf("") + " " + "a😀b".indexOf(0x1F600) + " " + "abc".indexOf('z') + " " + "abc".indexOf('a', -5));
        p("contains/starts", "hello".contains("ell") + " " + "hello".startsWith("lo", 3) + " " + "hello".endsWith("") + " " + "hello".startsWith("", 5) + " " + "hello".startsWith("h", -1) + " " + "hello".matches("h.*o") + " " + "hello".regionMatches(true, 1, "XELL", 1, 3));
        p("split", Arrays.toString("a,b,,c,,".split(",")) + " " + Arrays.toString("a,b,,c,,".split(",", -1)) + " " + Arrays.toString("a,b,,c".split(",", 2)) + " " + Arrays.toString("".split(",")) + " " + Arrays.toString(",a".split(",")) + " " + Arrays.toString("a1b22c333".split("\\d+")) + " " + Arrays.toString("a.b.c".split(".")) + " " + Arrays.toString("a.b.c".split("\\.")) + " " + Arrays.toString("abc".split("")) + " " + Arrays.toString(" a  b ".split("\\s+")) + " " + Arrays.toString("a|b".split("|")));
        p("split unicode", Arrays.toString("x😀y😀z".split("😀")) + " " + Arrays.toString("a😀b".split("")));
        p("replace", "aaa".replace("a", "b") + " " + "aaa".replace('a', 'c') + " " + "aaa".replace("aa", "x") + " " + "abc".replace("", "-") + " " + "a.b.c".replaceAll(".", "x") + " " + "a.b.c".replace(".", "x") + " " + "john smith".replaceAll("(\\w+) (\\w+)", "$2, $1") + " " + "aXbXc".replaceFirst("X", "\\$") + " " + "tab\there".replace("\t", "\\t"));
        t("replaceAll bad group", () -> "abc".replaceAll("a", "$1"));
        p("strip", "[" + "  \u2003x y\t\n".strip() + "][" + "  \u2003x y\t\n".trim() + "][" + "  x ".stripLeading() + "][" + "  x ".stripTrailing() + "] " + "   ".isBlank() + " " + "\u2003".isBlank() + " " + "".isEmpty() + " " + " ".isEmpty());
        p("repeat", "ab".repeat(3) + " [" + "x".repeat(0) + "] " + "".repeat(5).length());
        String sur = "a😀b\uD83D";
        p("length/codepoints", sur.length() + " " + sur.codePointCount(0, sur.length()) + " " + Arrays.toString(sur.chars().toArray()) + " " + Arrays.toString(sur.codePoints().toArray()) + " " + sur.offsetByCodePoints(0, 2) + " " + Character.isSurrogate(sur.charAt(1)) + " " + Character.isHighSurrogate(sur.charAt(4)));
        p("codePointBefore", sur.codePointBefore(3) + " " + sur.codePointAt(1) + " " + sur.codePointAt(2) + " " + new String(Character.toChars(0x10FFFF)).length() + " " + Character.charCount(0x10000) + " " + Character.isValidCodePoint(0x110000));
        p("valueOf(char[])", String.valueOf(new char[]{'a', 'b'}) + " " + String.copyValueOf(new char[]{'x', 'y', 'z'}, 1, 2) + " " + new String(new char[]{'q'}) + " " + String.valueOf(new char[0]).isEmpty() + " " + new String(new int[]{0x1F600, 65}, 0, 2));
        byte[] utf8 = "héllo😀".getBytes(StandardCharsets.UTF_8);
        byte[] latin1 = "héllo".getBytes(StandardCharsets.ISO_8859_1);
        byte[] utf16 = "hé".getBytes(StandardCharsets.UTF_16);
        p("getBytes", utf8.length + " " + Arrays.toString(utf8) + " " + latin1.length + " " + Arrays.toString(utf16) + " " + "😀".getBytes(StandardCharsets.US_ASCII)[0] + " " + Arrays.toString("é".getBytes(StandardCharsets.UTF_16LE)));
        p("new String(bytes)", new String(utf8, StandardCharsets.UTF_8) + " " + new String(new byte[]{(byte) 0xE9}, StandardCharsets.ISO_8859_1) + " " + new String(new byte[]{(byte) 0xFF, (byte) 0xC3, 0x41}, StandardCharsets.UTF_8) + " " + new String(new byte[]{(byte) 0xED, (byte) 0xA0, (byte) 0x80}, StandardCharsets.UTF_8).length() + " " + new String(new byte[]{(byte) 0xF0, (byte) 0x9F}, StandardCharsets.UTF_8).length() + " " + new String(new byte[]{72, 105}, 0, 1, StandardCharsets.US_ASCII));
        p("lone surrogate to UTF-8", Arrays.toString("\uD800x".getBytes(StandardCharsets.UTF_8)) + " " + Arrays.toString("x\uDC00".getBytes(StandardCharsets.UTF_8)));
        p("format d", String.format("%d|%5d|%-5d|%05d|%+d|%,d|%x|%X|%o|%(d|% d", 42, 42, 42, 42, 42, 1234567, 255, -255, 8, -7, 7));
        p("format long", String.format("%d %x %,d", Long.MIN_VALUE, -1L, Long.MAX_VALUE));
        p("format f", String.format("%f|%.2f|%10.3f|%-10.1f|%e|%.3E|%g|%a|%.0f|%.0f|%,.2f", Math.PI, 2.675, -1.5, 0.25, 12345.678, 0.000123, 0.0001, 1.0, 0.5, 1.5, 9876543.21));
        p("format special", String.format("%f %e %g %.1f %s", Double.NaN, Double.POSITIVE_INFINITY, -0.0, -0.04, -0.0));
        p("format s/c/b", String.format("%s|%10s|%-10s|%.2s|%S|%c|%c|%b|%b|%b|%h|%n|%%", "str", "right", "left", "trunc", "up", 'x', 0x1F600, null, "x", false, "hi").replace("\n", "\\n"));
        p("format index", String.format("%2$s %1$s %2$s %<s", "a", "b") + " " + String.format("%s %s", 1, null) + " " + String.format("%08.2f|%+.1e", -3.14159, 123456.0));
        t("format bad", () -> String.format("%d", "str"));
        t("format missing", () -> String.format("%s %s", "only"));
        t("format unknown", () -> String.format("%q", 1));
        p("formatted", "%s-%d".formatted("x", 5) + " " + "%.3f".formatted(1.0 / 3) + " " + "%b".formatted(1));
        p("format BigDecimal-ish", String.format("%.3f %.10f %.1f %.2f", 0.0005, 1e-10, 1e20, 1.005));
        String tb = """
            Text block
              indented "quotes" \
            joined
            trailing\s
            end""";
        p("text block", tb.replace("\n", "|"));
        p("join/valueOf misc", String.join("-", List.of("a", "b")) + " " + String.valueOf(3.0f) + " " + String.valueOf(true) + " " + "abc".concat("def") + " " + "a-b-c".lastIndexOf('-') + " " + "Mississippi".chars().filter(ch -> ch == 's').count());
        p("toCharArray", Arrays.toString("abc".toCharArray()) + " " + "abc".hashCode() + " " + "😀".hashCode() + " " + "".hashCode() + " " + "Aa".hashCode() + " " + "BB".hashCode() + " " + "polygenelubricants".hashCode() + " " + "a\u0000".hashCode());
        p("lines", "a\nb\r\nc\rd\n".lines().toList() + " " + "x\n\n".lines().count());
        p("indent/stripIndent", "a\n b".indent(2).replace("\n", "|") + " " + "  a\n   b".stripIndent().replace("\n", "|") + " " + "\\n\\t\\101".translateEscapes().replace("\n", "N").replace("\t", "T"));
        p("contentEquals", "abc".contentEquals(new StringBuilder("abc")) + " " + "abc".contentEquals("abd"));
        p("chars stream", "hello".chars().mapToObj(ch -> String.valueOf((char) (ch + 1))).reduce("", String::concat));
        p("Character", Character.isLetterOrDigit('_') + " " + Character.isUpperCase('Σ') + " " + Character.isAlphabetic(0x4E2D) + " " + Character.getType('a') + " " + Character.isIdeographic(0x4E2D) + " " + Character.UnicodeBlock.of('a') + " " + Character.UnicodeScript.of(0x0915) + " " + Character.getName('a') + " " + Character.toLowerCase(0x1E9E) + " " + Character.isEmoji(0x1F600));
        p("String.CASE_INSENSITIVE_ORDER", String.CASE_INSENSITIVE_ORDER.compare("abc", "ABD") + " " + "a".compareToIgnoreCase("A"));
        p("describeConstable", "s".describeConstable().get() + " " + "abc".transform(s -> s + "!"));
        StringBuilder big = new StringBuilder();
        for (int i = 0; i < 2000; i++) big.append((char) ('a' + i % 26));
        String bs = big.toString();
        p("long string ops", bs.length() + " " + bs.indexOf("xyz") + " " + bs.lastIndexOf("abc") + " " + bs.substring(1990) + " " + bs.toUpperCase().hashCode() + " " + bs.replace("a", "").length() + " " + bs.split("z").length);
    }
}

import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.Properties;

// String and StringBuilder contents across storage forms: ASCII, Latin-1
// (U+0080-U+00FF), other BMP text, supplementary characters (surrogate pairs)
// and lone surrogates. Every operation prints its result so the JVM run is the
// expected output.
public class StringStorage {
    static final String ASCII = "hello, world";
    static final String LATIN = "caf\u00e9 cr\u00e8me \u00ff\u00a0\u0080";
    static final String BMP = "\u4f60\u597d \u03b1\u03b2\u03b3 \u20ac";
    static final String SUPP = "a\ud83d\ude00b\ud834\udd1ec";
    static final String LONE_HIGH = "x\ud800y";
    static final String LONE_LOW = "x\udc00y";
    static final String HIGH_END = "end\ud83d";
    static final String LOW_START = "\ude00start";
    static final String[] ALL = {"", ASCII, LATIN, BMP, SUPP, LONE_HIGH, LONE_LOW, HIGH_END, LOW_START,
        "\u0000nul", "\u00ff", "\u0100", "\uffff", "\ud800\udc00"};

    static int checksum;

    static String show(String s) {
        StringBuilder b = new StringBuilder("[");
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c >= 0x20 && c < 0x7f) {
                b.append(c);
            } else {
                b.append(String.format("\\u%04x", (int) c));
            }
        }
        return b.append(']').toString();
    }

    static void p(String label, Object value) {
        String text = value instanceof String s ? show(s) : String.valueOf(value);
        System.out.println(label + " " + text);
    }

    static String computed(String s) {
        // A String with the same text that is not the literal.
        return new StringBuilder(s).toString();
    }

    public static void main(String[] args) throws Exception {
        basics();
        comparisons();
        searching();
        slicing();
        conversions();
        bytes();
        interning();
        builders();
        concat();
        collections();
        properties();
        System.out.println("checksum " + checksum);
    }

    static void basics() {
        for (String s : ALL) {
            p("len", s.length() + " " + show(s));
            int sum = 0;
            for (int i = 0; i < s.length(); i++) {
                sum = sum * 31 + s.charAt(i);
            }
            p("chars", sum + " hash=" + s.hashCode() + " empty=" + s.isEmpty() + " blank=" + s.isBlank());
            p("cps", s.codePointCount(0, s.length()) + " " + Arrays.toString(s.codePoints().toArray()));
            if (s.length() > 0) {
                p("cpAt", s.codePointAt(0) + " " + s.codePointBefore(s.length()));
            }
            try {
                s.charAt(s.length());
                p("charAt", "no exception");
            } catch (StringIndexOutOfBoundsException e) {
                p("charAt", e.getMessage());
            }
            try {
                s.charAt(-1);
            } catch (StringIndexOutOfBoundsException e) {
                p("charAt-1", e.getMessage());
            }
        }
    }

    static void comparisons() {
        for (String a : ALL) {
            for (String b : ALL) {
                int c = Integer.signum(a.compareTo(b));
                int ci = Integer.signum(a.compareToIgnoreCase(b));
                checksum = checksum * 7 + c * 3 + ci + (a.equals(b) ? 11 : 0) + (a.equalsIgnoreCase(b) ? 13 : 0);
            }
            String copy = computed(a);
            p("eq", a.equals(copy) + " " + (a.hashCode() == copy.hashCode()) + " " + a.contentEquals(new StringBuilder(a)));
        }
        p("cmp", Integer.signum("\u00e9".compareTo("\u0100")) + " " + Integer.signum("\uffff".compareTo("\ud83d\ude00")));
        p("cmp2", Integer.signum("abc".compareTo("ab\u00e9")) + " " + Integer.signum("ab\u00e9".compareTo("ab\u4f60")));
        p("regionMatches", "Caf\u00c9".regionMatches(true, 0, LATIN, 0, 4) + " " + SUPP.regionMatches(1, "\ud83d\ude00", 0, 2));
    }

    static void searching() {
        String[] needles = {"o", "\u00e9", "\u4f60", "\ud83d\ude00", "\ud83d", "\ude00", "b", "", "cr\u00e8me", "\ud800"};
        for (String s : ALL) {
            for (String n : needles) {
                p("idx", s.indexOf(n) + " " + s.lastIndexOf(n) + " " + s.contains(n) + " " + s.startsWith(n)
                    + " " + s.endsWith(n) + " " + s.indexOf(n, 2) + " " + s.lastIndexOf(n, 3));
            }
            int[] chars = {'o', 0xe9, 0x4f60, 0x1f600, 0xd83d, 0xde00, 0xd800, 0xdc00, 'c'};
            for (int ch : chars) {
                checksum = checksum * 5 + s.indexOf(ch) + 3 * s.lastIndexOf(ch) + 7 * s.indexOf(ch, 1);
            }
        }
        p("idxSupp", SUPP.indexOf(0x1f600) + " " + SUPP.indexOf(0x1d11e) + " " + SUPP.lastIndexOf(0xde00));
    }

    static void slicing() {
        for (String s : ALL) {
            for (int b = 0; b <= s.length(); b++) {
                for (int e = b; e <= s.length(); e++) {
                    String part = s.substring(b, e);
                    checksum = checksum * 31 + part.hashCode() + part.length();
                }
            }
            p("trim", s.trim() + "|" + s.strip() + "|" + (" \u00a0" + s + "\t").strip());
            p("case", s.toUpperCase() + "|" + s.toLowerCase());
            p("replace", s.replace('o', '\u00f6') + "|" + s.replace('\u00e9', 'e') + "|" + s.replace("\ud83d\ude00", "<smile>"));
            p("repeat", s.repeat(2));
            p("split", Arrays.toString(s.split(" ")));
            p("chars", Arrays.toString(s.toCharArray()).hashCode());
            p("subSeq", s.subSequence(0, Math.min(3, s.length())));
        }
        p("subPair", SUPP.substring(1, 2) + " " + SUPP.substring(2, 3) + " " + SUPP.substring(2));
        p("join", String.join("\u00b7", "a", "\u00e9", "\u4f60", "\ud83d\ude00"));
        p("format", String.format("%s|%5s|%-4s|%c|%c", "\u00e9t\u00e9", "\u4f60", "\u00ff", 0xe9, 0x1f600));
    }

    static void conversions() {
        for (String s : ALL) {
            char[] cs = s.toCharArray();
            String back = new String(cs);
            p("fromChars", back.equals(s) + " " + String.valueOf(cs, 0, cs.length).equals(s) + " "
                + String.copyValueOf(cs).hashCode());
            int[] cps = s.codePoints().toArray();
            p("fromCps", new String(cps, 0, cps.length).equals(s));
            char[] dst = new char[s.length() + 2];
            s.getChars(0, s.length(), dst, 1);
            p("getChars", new String(dst, 1, s.length()).equals(s));
        }
        p("valueOf", String.valueOf('\u00e9') + String.valueOf('\u4f60') + String.valueOf((char) 0xd800));
        p("chars", new String(new char[] {'\ud83d', '\ude00'}).length());
        p("cp", new StringBuilder().appendCodePoint(0x1f600).appendCodePoint(0xe9).toString());
        p("toChars", new String(Character.toChars(0x10ffff)));
    }

    static void bytes() throws Exception {
        String[] samples = {ASCII, LATIN, BMP, SUPP, "\u00ff\u0100"};
        for (String s : samples) {
            byte[] utf8 = s.getBytes(StandardCharsets.UTF_8);
            byte[] latin = s.getBytes(StandardCharsets.ISO_8859_1);
            byte[] utf16 = s.getBytes(StandardCharsets.UTF_16BE);
            p("bytes", utf8.length + " " + Arrays.hashCode(utf8) + " " + latin.length + " " + Arrays.hashCode(latin)
                + " " + utf16.length + " " + Arrays.hashCode(utf16));
            p("decode", new String(utf8, StandardCharsets.UTF_8).equals(s) + " "
                + new String(utf16, StandardCharsets.UTF_16BE).equals(s) + " "
                + show(new String(latin, StandardCharsets.ISO_8859_1)));
        }
        // A lone surrogate is unmappable: the JDK writes '?'.
        for (String s : new String[] {LONE_HIGH, LONE_LOW, HIGH_END, LOW_START}) {
            p("loneBytes", Arrays.toString(s.getBytes()) + " " + Arrays.toString(s.getBytes(StandardCharsets.UTF_8))
                + " " + Arrays.toString(s.getBytes("UTF-8")));
        }
        byte[] high = {(byte) 0xe9, (byte) 0xff, 0x41, (byte) 0x80};
        p("latin1", new String(high, StandardCharsets.ISO_8859_1));
        p("badUtf8", new String(high, StandardCharsets.UTF_8));
        p("ascii", show(new String("\u00e9a".getBytes(StandardCharsets.US_ASCII), StandardCharsets.US_ASCII)));
    }

    static void interning() {
        for (String s : ALL) {
            String c = computed(s);
            p("intern", (c.intern() == s) + " " + (c == s && !s.isEmpty()));
        }
        String latin = computed("\u00e9\u00e8");
        p("internNew", latin.intern() == latin.intern());
        p("internLit", computed("caf\u00e9 cr\u00e8me \u00ff\u00a0\u0080").intern() == LATIN);
    }

    static void builders() {
        StringBuilder b = new StringBuilder();
        b.append("abc").append('\u00e9').append(1).append(2L).append(true).append(1.5).append('x');
        p("sb1", b + " " + b.length());
        b.append('\u4f60');
        p("sb2", b + " " + b.length() + " " + b.indexOf("\u00e9") + " " + b.lastIndexOf("c"));
        b.append('\ud83d');
        p("sbHigh", b.length() + " " + b.charAt(b.length() - 1));
        b.append('\ude00');
        p("sbPair", b + " " + b.length() + " " + b.codePointAt(b.length() - 2));
        b.setCharAt(0, '\u0101');
        b.insert(1, "\u00ff").insert(0, 'Z').deleteCharAt(2);
        p("sbEdit", b);
        b.reverse();
        p("sbRev", b);
        b.setLength(3);
        p("sbLen", b + " " + b.length());
        b.setLength(5);
        p("sbGrow", b + " " + b.length());
        b.replace(0, 2, "\ud834\udd1e");
        p("sbRepl", b + " " + b.length());
        b.delete(0, 1);
        p("sbDel", b + " " + b.length());
        StringBuilder latin = new StringBuilder("\u00e9");
        for (int i = 0; i < 100; i++) {
            latin.append((char) (0x80 + i));
        }
        latin.append('\u0100');
        p("sbWiden", latin.length() + " " + latin.toString().hashCode() + " " + latin.charAt(100));
        StringBuilder chars = new StringBuilder();
        for (char c = 0; c < 0x300; c += 7) {
            chars.append(c);
        }
        p("sbChars", chars.toString().hashCode() + " " + chars.length() + " " + chars.substring(10, 20));
        StringBuffer sbuf = new StringBuffer("\u00e9");
        sbuf.append("\u4f60").append('\ud83d').append('\ude00').insert(0, 1.25f);
        p("sbuf", sbuf + " " + sbuf.length());
        StringBuilder self = new StringBuilder("\u00e9x");
        self.append(self);
        p("sbSelf", self);
        StringBuilder cs = new StringBuilder();
        cs.append((CharSequence) SUPP, 1, 3).append(BMP, 0, 2).append(new char[] {'\u00e9', 'q'}, 0, 2);
        p("sbCs", cs + " " + cs.compareTo(new StringBuilder(cs.toString())));
        p("sbCps", Arrays.toString(new StringBuilder(SUPP).codePoints().toArray()));
    }

    static void concat() {
        for (String s : ALL) {
            String c = s + 1 + '\u00e9' + s + 2.5 + '\u4f60' + true + s;
            checksum = checksum * 3 + c.hashCode();
            p("concat", s.concat(s) + "|" + (s + "|" + 'x'));
        }
        char hi = '\ud83d';
        char lo = '\ude00';
        p("pairConcat", ("" + hi) + lo);
        p("pairConcat2", ("a" + hi).concat(lo + "b"));
        p("pairConcat3", ("" + hi + lo).length());
    }

    static void collections() {
        Map<String, Integer> map = new HashMap<>();
        for (int i = 0; i < ALL.length; i++) {
            map.put(ALL[i], i);
            map.put(computed(ALL[i]) + "!", -i);
        }
        int sum = 0;
        for (String s : ALL) {
            sum = sum * 3 + map.get(computed(s)) + map.get(s + "!");
        }
        p("map", sum + " " + map.size());
        String[] sorted = ALL.clone();
        Arrays.sort(sorted);
        StringBuilder order = new StringBuilder();
        for (String s : sorted) {
            order.append(show(s));
        }
        p("sorted", order.toString());
        switch (computed(LATIN)) {
            case "caf\u00e9 cr\u00e8me \u00ff\u00a0\u0080" -> p("switch", "latin");
            default -> p("switch", "none");
        }
    }

    static void properties() {
        Properties props = new Properties();
        props.setProperty("k\u00e9y", "v\u00e4lue");
        props.setProperty("\u4f60", "\ud83d\ude00");
        p("prop", props.getProperty("k\u00e9y") + props.getProperty(computed("\u4f60")));
        System.setProperty("stringstorage.\u00e9", "\u00ff\u4f60");
        p("sysprop", System.getProperty("stringstorage.\u00e9"));
        java.io.File f = new java.io.File("/tmp/caf\u00e9/\u4f60.txt");
        p("file", f.getName() + " " + f.getParent() + " " + f.getPath().length());
    }
}

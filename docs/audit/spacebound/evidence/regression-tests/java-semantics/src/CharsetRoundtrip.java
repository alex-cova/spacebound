// Decoding random and malformed bytes and encoding strings with lone surrogates in
// the standard charsets: replacement characters, CharsetDecoder error reporting,
// Reader/Writer streams split across buffers.
import java.io.*;
import java.nio.*;
import java.nio.charset.*;
import java.util.*;

public class CharsetRoundtrip {
    static long seed = 42;
    static int next(int n) { seed = seed * 6364136223846793005L + 1442695040888963407L; return (int) Math.floorMod(seed >>> 33, (long) n); }
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static String hex(byte[] b) { StringBuilder sb = new StringBuilder(); for (byte x : b) sb.append(String.format("%02x", x & 0xFF)); return sb.toString(); }
    static String chars(String s) { StringBuilder sb = new StringBuilder(); for (int i = 0; i < s.length(); i++) sb.append(Integer.toHexString(s.charAt(i))).append('.'); return sb.toString(); }

    public static void main(String[] args) throws Exception {
        String[] names = {"UTF-8", "UTF-16", "UTF-16BE", "UTF-16LE", "UTF-32", "ISO-8859-1", "US-ASCII", "windows-1252", "windows-1251", "IBM437", "Shift_JIS", "EUC-KR", "GB18030", "Big5", "x-UTF-32LE-BOM", "CESU-8"};
        for (String n : names) {
            Charset cs;
            try { cs = Charset.forName(n); } catch (Exception e) { p(n, e.getClass().getSimpleName()); continue; }
            long hd = 0, he = 0;
            for (int i = 0; i < 1500; i++) {
                byte[] b = new byte[next(12)];
                for (int j = 0; j < b.length; j++) {
                    b[j] = (byte) switch (next(4)) { case 0 -> 0x80 + next(64); case 1 -> 0xC0 + next(64); case 2 -> next(128); default -> next(256); };
                }
                hd = hd * 31 + new String(b, cs).hashCode();
                char[] c = new char[next(8)];
                for (int j = 0; j < c.length; j++) {
                    c[j] = (char) switch (next(4)) { case 0 -> 0xD800 + next(0x800); case 1 -> next(128); case 2 -> 0x80 + next(0x780); default -> next(0x10000); };
                }
                if (cs.canEncode()) he = he * 31 + Arrays.hashCode(new String(c).getBytes(cs));
            }
            p(n + " sweep", hd + " " + he);
        }
        byte[][] malformed = {
            {(byte) 0xC3}, {(byte) 0xC0, (byte) 0xAF}, {(byte) 0xED, (byte) 0xA0, (byte) 0x80}, {(byte) 0xF4, (byte) 0x90, (byte) 0x80, (byte) 0x80},
            {(byte) 0xE2, (byte) 0x82}, {(byte) 0xF0, (byte) 0x9F, (byte) 0x98, (byte) 0x41}, {(byte) 0x80, (byte) 0x80}, {(byte) 0xEF, (byte) 0xBB, (byte) 0xBF, 0x41},
            {(byte) 0xF8, (byte) 0x88, (byte) 0x80, (byte) 0x80, (byte) 0x80}, {(byte) 0xE0, (byte) 0x80, (byte) 0x41}};
        for (byte[] b : malformed) {
            String s = new String(b, StandardCharsets.UTF_8);
            String report;
            try {
                CharsetDecoder d = StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT);
                report = chars(d.decode(ByteBuffer.wrap(b)).toString());
            } catch (CharacterCodingException e) { report = e.getClass().getSimpleName() + " " + e.getMessage(); }
            p("utf8 " + hex(b), chars(s) + " | " + report);
        }
        String surrogates = "a\uD800b\uDC00c\uD83D\uDE00\uDBFF";
        p("encode surrogates utf8", hex(surrogates.getBytes(StandardCharsets.UTF_8)));
        p("encode surrogates utf16", hex(surrogates.getBytes(StandardCharsets.UTF_16)));
        p("encode surrogates latin1", hex(surrogates.getBytes(StandardCharsets.ISO_8859_1)));
        p("encode surrogates ascii", hex(surrogates.getBytes(StandardCharsets.US_ASCII)));
        try {
            StandardCharsets.UTF_8.newEncoder().encode(CharBuffer.wrap("x\uD800"));
        } catch (CharacterCodingException e) { p("encoder report", e.getClass().getSimpleName() + " " + e.getMessage()); }
        // Multi-byte characters split across reader buffer refills.
        StringBuilder big = new StringBuilder();
        for (int i = 0; i < 20000; i++) big.append((char) ('a' + i % 26)).append(i % 3 == 0 ? "é€😀" : "");
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (Writer w = new OutputStreamWriter(out, StandardCharsets.UTF_8)) { for (int i = 0; i < big.length(); i += 7) w.write(big.substring(i, Math.min(big.length(), i + 7))); }
        byte[] bytes = out.toByteArray();
        StringBuilder back = new StringBuilder();
        try (Reader r = new InputStreamReader(new ByteArrayInputStream(bytes), StandardCharsets.UTF_8)) {
            char[] buf = new char[13];
            int got;
            while ((got = r.read(buf)) != -1) back.append(buf, 0, got);
        }
        p("stream roundtrip", bytes.length + " " + back.toString().equals(big.toString()) + " " + back.toString().hashCode());
        p("available charsets has", Charset.availableCharsets().keySet().containsAll(List.of("UTF-8", "US-ASCII", "ISO-8859-1", "windows-1252", "Shift_JIS")));
        p("aliases", Charset.forName("utf8").name() + " " + Charset.forName("latin1").name() + " " + Charset.isSupported("nope"));
        try { Charset.forName("nope-charset"); } catch (UnsupportedCharsetException e) { p("unsupported", e.getMessage()); }
        try { new String(new byte[1], "bad name!"); } catch (UnsupportedEncodingException e) { p("bad encoding", e.getMessage()); }
    }
}

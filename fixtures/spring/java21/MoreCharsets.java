import java.io.*;
import java.nio.*;
import java.nio.charset.*;
import java.util.*;
import java.util.zip.CRC32;

/** Every charset of the JDK, in both directions. */
public class MoreCharsets {
    public static void main(String[] args) throws Exception {
        int count = 0;
        for (var each : Charset.availableCharsets().entrySet()) {
            var set = each.getValue();
            var line = new StringBuilder(each.getKey()).append(' ').append(set.getClass().getSimpleName()).append(' ').append(set.aliases().size());
            // Two bytes of every kind, as text.
            var bytes = new byte[3 * 65536];
            for (int i = 0; i < 65536; i++) {
                bytes[3 * i] = (byte) (i >> 8);
                bytes[3 * i + 1] = (byte) i;
                bytes[3 * i + 2] = 'a';
            }
            var crc = new CRC32();
            crc.update(new String(bytes, set).getBytes("UTF-8"));
            line.append(' ').append(Long.toHexString(crc.getValue()));
            if (set.canEncode()) {
                var encoder = set.newEncoder();
                var all = new CRC32();
                int known = 0;
                for (int c = 0; c < 0x30000; c += c < 0x10000 ? 5 : 97) {
                    if (c >= 0xD800 && c < 0xE000) {
                        continue;
                    }
                    var text = Character.toString(c);
                    if (encoder.canEncode(text)) {
                        known++;
                        all.update(text.getBytes(set));
                    }
                }
                line.append(' ').append(known).append(' ').append(Long.toHexString(all.getValue()));
            }
            System.out.println(line);
            count++;
        }
        System.out.println(count);
        System.out.println(Charset.forName("sjis") + " " + Charset.isSupported("csWindows31J") + " " + Charset.forName("euckr").name() + " " + Charset.isSupported("nothing"));
        try {
            Charset.forName("x-nothing");
        } catch (UnsupportedCharsetException e) {
            System.out.println(e);
        }
        var out = new ByteArrayOutputStream();
        try (var writer = new OutputStreamWriter(out, "ISO-2022-KR")) {
            writer.write("한국어 text");
        }
        System.out.println(HexFormat.of().formatHex(out.toByteArray()));
        System.out.println(new BufferedReader(new InputStreamReader(new ByteArrayInputStream(out.toByteArray()), "ISO-2022-KR")).readLine());
        var decoder = Charset.forName("Shift_JIS").newDecoder();
        try {
            decoder.decode(ByteBuffer.wrap(new byte[] {(byte) 0x81}));
        } catch (MalformedInputException e) {
            System.out.println(e.getMessage());
        }
    }
}

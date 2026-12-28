import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.ByteBuffer;
import java.nio.CharBuffer;
import java.nio.charset.Charset;
import java.nio.charset.UnsupportedCharsetException;
import java.util.Arrays;
import java.util.HexFormat;

/** The charsets of java.base, which the JDK finds by name in a table. */
public class Charsets {
    /** Those of East Asia are in java.base on Linux only. Elsewhere jdk.charsets has them, which programs do not have. */
    private static String[] names(String everywhere, String onLinux) {
        return (System.getProperty("os.name").equals("Linux") ? everywhere + " " + onLinux : everywhere).split(" ");
    }

    public static void main(String[] args) throws IOException {
        String text = "A\u00e9\u20ac\u0416\u05d0\u0e01\u3042\u4e2d\uac00\ud83d\ude00~";
        for (String name : names("CESU-8 IBM437 IBM850 IBM852 IBM866 ISO-8859-2 ISO-8859-5 ISO-8859-7 ISO-8859-9 latin9 "
                + "ISO-8859-16 KOI8-R KOI8-U windows-1250 cp1251 windows-1252 Windows-1253 windows-1254 windows-1257 "
                + "UTF-16 UTF-32 UTF-32BE X-UTF-32LE-BOM US-ASCII utf8", "Big5 Big5-HKSCS GB2312 EUC-JP EUC-KR GB18030 GBK "
                + "JIS_X0201 windows-31j Shift_JIS TIS-620")) {
            Charset charset = Charset.forName(name);
            byte[] bytes = text.getBytes(charset);
            System.out.println(name + " " + charset + " " + HexFormat.of().formatHex(bytes) + " "
                    + new String(bytes, name) + " " + charset.aliases().size() + " " + charset.newEncoder().maxBytesPerChar()
                    + " " + charset.contains(Charset.forName("US-ASCII")));
        }
        byte[] all = new byte[256];
        for (int i = 0; i < all.length; i++) {
            all[i] = (byte) i;
        }
        for (String name : names("windows-1252 ISO-8859-15", "Shift_JIS Big5 GB18030 EUC-JP")) {
            System.out.println(name + " " + Arrays.hashCode(new String(all, name).toCharArray()));
        }
        CharBuffer decoded = Charset.forName("windows-1251").decode(ByteBuffer.wrap(new byte[] {(byte) 0xc6, 'x'}));
        System.out.println(decoded);
        var reader = new InputStreamReader(new ByteArrayInputStream(new byte[] {(byte) 0x80, (byte) 0x93}), "Cp1252");
        System.out.println((char) reader.read() + " " + (char) reader.read() + " " + reader.getEncoding());
        System.out.println(Charset.isSupported("windows-1252") + " " + Charset.isSupported("none"));
        System.out.println(Charset.availableCharsets().containsKey("windows-1252"));
        try {
            Charset.forName("none");
        } catch (UnsupportedCharsetException e) {
            System.out.println(e);
        }
    }
}

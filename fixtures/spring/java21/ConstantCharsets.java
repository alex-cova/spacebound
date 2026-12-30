import java.nio.charset.*;
import java.util.HexFormat;

/** Constant names that only java.base has, so the program needs no other charsets. */
public class ConstantCharsets {
    public static void main(String[] args) throws Exception {
        System.out.println(HexFormat.of().formatHex("Grüße €".getBytes("windows-1252")));
        System.out.println(new String(new byte[] {(byte) 0xC0, (byte) 0xD1}, "KOI8-R"));
        System.out.println(Charset.forName("Cp1252").name() + " " + Charset.forName("latin9") + " " + Charset.isSupported("IBM437"));
    }
}

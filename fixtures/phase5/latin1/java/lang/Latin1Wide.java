package java.lang;

// The package-private String(byte[], byte) constructor with coder 1 (UTF16):
// two bytes per unit in the platform's byte order.
public class Latin1Wide {
    public static void main(String[] args) {
        byte[] b = new byte[] {0x00, 0x41, 0x41, 0x00};
        String s = new String(b, (byte) 1);
        System.out.println(s.length() + " " + (int) s.charAt(0) + " " + (int) s.charAt(1));
    }
}

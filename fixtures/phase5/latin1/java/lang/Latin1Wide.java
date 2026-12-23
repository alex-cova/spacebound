package java.lang;

public class Latin1Wide {
    public static void main(String[] args) {
        try {
            byte[] b = new byte[] {0x00, 0x41};
            new String(b, (byte) 1);
            System.out.println("missing");
        } catch (InternalError e) {
            System.out.println(e.getMessage());
        }
    }
}

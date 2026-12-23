package java.lang;

public class Latin1New {
    public static void main(String[] args) {
        byte[] b = new byte[] {0x00, 0x41, (byte) 0xE9};
        String s = new String(b, (byte) 0);
        System.out.println(s.length());
        System.out.println((int) s.charAt(0));
        System.out.println((int) s.charAt(1));
        System.out.println((int) s.charAt(2));
        String empty = new String(new byte[0], (byte) 0);
        System.out.println(empty.length());
        System.out.println(empty.equals(""));
    }
}

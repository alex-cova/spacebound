public class ByteStore {
    public static void main(String[] args) {
        byte[] b = new byte[1];
        b[0] = (byte) 256;
        System.out.println("cast256=" + b[0]);
        int v = 256;
        b[0] = (byte) v;
        System.out.println("castVar=" + b[0]);
        // bastore of 256 without a source-level cast is impossible in Java;
        // emit via a helper compiled separately if needed. Here store 255 and -1.
        b[0] = (byte) 255;
        System.out.println("255=" + b[0]);
        b[0] = (byte) -1;
        System.out.println("m1=" + b[0]);
        char[] c = new char[1];
        c[0] = (char) 65536;
        System.out.println("char=" + (int) c[0]);
        short[] s = new short[1];
        s[0] = (short) 65536;
        System.out.println("short=" + s[0]);
    }
}

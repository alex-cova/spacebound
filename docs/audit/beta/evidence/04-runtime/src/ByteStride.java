public class ByteStride {
    public static void main(String[] args) {
        byte[] b = new byte[4];
        b[0] = 1; b[1] = 2; b[2] = 3; b[3] = 4;
        System.out.println("b=" + b[0] + "," + b[1] + "," + b[2] + "," + b[3]);
        System.out.println("len=" + b.length);
        boolean[] z = new boolean[2];
        z[0] = true;
        System.out.println("z=" + z[0] + "," + z[1]);
    }
}

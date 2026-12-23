public class ArrayClone {
    public static void main(String[] args) {
        int[] a = new int[] {1, 2, 3};
        int[] b = a.clone();
        System.out.println(b.length);
        System.out.println(b[0]);
        System.out.println(b[2]);
        System.out.println(a == b ? 1 : 0);
        b[0] = 9;
        System.out.println(a[0]);

        byte[] bytes = new byte[] {1, (byte) 0xE9};
        byte[] bc = bytes.clone();
        System.out.println(bc.length);
        System.out.println(bc[1] & 0xff);

        long[] longs = new long[] {9L, -2L};
        long[] lc = longs.clone();
        System.out.println(lc.length);
        System.out.println(lc[1]);

        Object shared = "z";
        Object[] oa = new Object[] {shared, null};
        Object[] oc = oa.clone();
        System.out.println(oc.length);
        System.out.println(oc[0] == shared ? 1 : 0);
        System.out.println(oc[1] == null ? 1 : 0);
        System.out.println(oa == oc ? 1 : 0);

        int[] inner = new int[] {7};
        int[][] m = new int[1][];
        m[0] = inner;
        int[][] c = m.clone();
        System.out.println(c.length);
        System.out.println(c[0] == inner ? 1 : 0);
        System.out.println(c[0][0]);
    }
}

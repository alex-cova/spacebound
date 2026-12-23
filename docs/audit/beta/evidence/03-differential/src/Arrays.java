public class Arrays {
    public static void main(String[] args) {
        int[] a = new int[] {1, 2, 3};
        a[1] = 9;
        System.out.println("len=" + a.length + " a1=" + a[1]);
        String[] s = new String[] {"x", "y"};
        System.out.println("s0=" + s[0] + " s1=" + s[1]);
        int[][] m = new int[2][3];
        m[1][2] = 7;
        System.out.println("m=" + m.length + "x" + m[1].length + " v=" + m[1][2]);
        try {
            System.out.println(a[3]);
        } catch (ArrayIndexOutOfBoundsException e) {
            System.out.println("aioobe=" + e.getMessage());
        }
        try {
            int[] n = null;
            System.out.println(n[0]);
        } catch (NullPointerException e) {
            System.out.println("npe-array=" + e.getClass().getName());
        }
        Object[] objs = new String[1];
        try {
            objs[0] = Integer.valueOf(1);
            System.out.println("store-ok");
        } catch (ArrayStoreException e) {
            System.out.println("astore=" + e.getClass().getName());
        }
    }
}

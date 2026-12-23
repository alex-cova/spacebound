package feature;

/** JDK natives / intrinsics: `System.arraycopy`, `lineSeparator`, `nanoTime`. */
final class NativeSuite {
    static void run() {
        int[] src = {1, 2, 3, 4};
        int[] dst = new int[6];
        System.arraycopy(src, 1, dst, 2, 2);
        System.out.println("nat:cpy " + (dst[2] + dst[3]));
        Object[] a = {"x", null, "y"};
        Object[] b = new Object[4];
        System.arraycopy(a, 0, b, 1, 3);
        System.out.println("nat:ref " + (b[1] == a[0] && b[2] == null ? 1 : 0));
        byte[] bytes = {7, 9};
        byte[] copy = bytes.clone();
        System.arraycopy(bytes, 0, copy, 0, bytes.length);
        System.out.println("nat:byte " + (copy[0] + copy[1]));
        String ls = System.lineSeparator();
        System.out.println("nat:ls " + ls.length());
        long t0 = System.nanoTime();
        long t1 = System.nanoTime();
        System.out.println("nat:time " + (t1 >= t0 ? 1 : 0));
    }
}
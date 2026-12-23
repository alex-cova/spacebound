package feature;

/** Primitive widening and narrowing conversions (`i2*`, `l2*`, `f2*`, `d2*`, …). */
final class CastSuite {
    static void run() {
        int i = 300;
        long l = 8589934593L;
        float f = 1.875f;
        double d = 1.125;
        System.out.println("cast:byte " + (byte) i);
        System.out.println("cast:short " + (short) 70000);
        System.out.println("cast:char " + (char) i);
        System.out.println("cast:i2l " + (int) l);
        System.out.println("cast:l2i " + (int) l);
        System.out.println("cast:i2f " + (int) f);
        System.out.println("cast:f2i " + (int) f);
        System.out.println("cast:i2d " + (int) d);
        System.out.println("cast:d2i " + (int) d);
        System.out.println("cast:f2d " + (int) (double) f);
        System.out.println("cast:d2f " + (int) (float) d);
        System.out.println("cast:l2f " + (int) (float) l);
        System.out.println("cast:l2d " + (int) (double) l);
        System.out.println("cast:f2l " + (int) (long) f);
        System.out.println("cast:d2l " + (long) d);
        System.out.println("cast:box " + (int) (Integer) 9);
    }
}
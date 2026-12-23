package feature;

/** Primitives, widening/narrowing, boxing, and float/double compares. */
final class PrimitivesSuite {
    static volatile int vol = 1;

    static void run() {
        System.out.println("prim:i " + (2147483647 + 1));
        System.out.println("prim:l " + (1L << 40));
        System.out.println("prim:div " + (-2147483648 / -1));
        System.out.println("prim:rem " + (-2147483648 % -1));
        System.out.println("prim:ishl " + (1 << 33));
        System.out.println("prim:ushr " + (-1 >>> 1));
        System.out.println("prim:byte " + (byte) 300);
        System.out.println("prim:short " + (short) 70000);
        System.out.println("prim:char " + (int) 'A');
        System.out.println("prim:bool " + (true && !false));
        float f = 1.5f;
        float nan = 0.0f / 0.0f;
        System.out.println("prim:f " + (int) (f + 2.5f));
        System.out.println("prim:nan " + (nan != nan ? 1 : 0));
        double d = strict();
        System.out.println("prim:d " + (int) d);
        Integer boxed = 42;
        int unboxed = boxed;
        System.out.println("prim:box " + (unboxed + boxed));
        vol = vol + 1;
        System.out.println("prim:vol " + vol);
    }

    @SuppressWarnings("unused")
    static strictfp double strict() {
        return 3.0 * 0.1;
    }
}
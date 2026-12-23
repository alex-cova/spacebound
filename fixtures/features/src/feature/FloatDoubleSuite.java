package feature;

/** `float` / `double` ops, compares, NaN, and static fields (phase-5 parity). */
final class FloatDoubleSuite {
    static float sf = 1.5f;
    static double sd = 2.5;

    static void run() {
        float f = 1.5f;
        float g = 2.5f;
        System.out.println("fp:add " + (int) (f + g));
        System.out.println("fp:sub " + (int) (g - f));
        System.out.println("fp:mul " + (int) (f * g));
        System.out.println("fp:div " + (int) (g / f));
        System.out.println("fp:rem " + (int) (5.5f % 2.0f));
        System.out.println("fp:cmp " + (f < g ? 1 : 0));
        System.out.println("fp:eq " + (f == f ? 1 : 0));
        float nan = 0.0f / 0.0f;
        System.out.println("fp:nan " + (nan != nan ? 1 : 0));
        System.out.println("fp:ord " + (nan < nan ? 1 : 0));
        System.out.println("fp:nani " + (int) nan);
        System.out.println("fp:inf " + (int) (1.0f / 0.0f));
        System.out.println("fp:ninf " + (int) (-1.0f / 0.0f));
        System.out.println("fp:flt " + (int) (float) 16777217);
        double d = 1.5;
        System.out.println("fp:dadd " + (int) (d + sd));
        System.out.println("fp:dm " + (long) (d * 2.0));
        System.out.println("fp:dcst " + (int) 2147483648.0);
        System.out.println("fp:dsat " + (int) (-2147483649.0));
        float[] fa = new float[2];
        fa[0] = f;
        fa[1] = g;
        System.out.println("fp:arrf " + (int) (fa[0] + fa[1]));
        double[] da = new double[1];
        da[0] = sd;
        System.out.println("fp:arrd " + (int) da[0]);
        System.out.println("fp:sf " + (int) sf);
        System.out.println("fp:mix " + (int) (sf * (float) sd));
    }
}
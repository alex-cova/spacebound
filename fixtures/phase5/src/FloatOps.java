public class FloatOps {
    static float sf = 1.5f;
    static double sd = 2.5;

    public static void main(String[] args) {
        float f = 1.5f;
        float g = 2.5f;
        System.out.println((int)(f + g));
        System.out.println((int)(g - f));
        System.out.println((int)(f * g));
        System.out.println((int)(g / f));
        System.out.println((int)(5.5f % 2.0f));
        System.out.println(f < g ? 1 : 0);
        System.out.println(f == f ? 1 : 0);
        float n = 0.0f / 0.0f;
        System.out.println(n == n ? 1 : 0);
        System.out.println(n < n ? 1 : 0);
        System.out.println((int)n);
        System.out.println((int)(1.0f / 0.0f));
        System.out.println((int)(-1.0f / 0.0f));
        System.out.println((int)(float)16777217);
        double d = 1.5;
        System.out.println((int)(d + sd));
        System.out.println((long)(d * 2.0));
        System.out.println((int)2147483648.0);
        System.out.println((int)(-2147483649.0));
        float[] a = new float[2];
        a[0] = f;
        a[1] = g;
        System.out.println((int)(a[0] + a[1]));
        double[] b = new double[1];
        b[0] = sd;
        System.out.println((int)b[0]);
        System.out.println((int)sf);
        System.out.println((int)(sf * (float)sd));
    }
}

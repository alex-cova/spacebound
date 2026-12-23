package feature;

/** Methods returning `long`, `float`, and `double` (two-slot returns). */
final class ReturnWideSuite {
    static void run() {
        System.out.println("wide:jl " + (int) jl(9L));
        System.out.println("wide:lf " + (int) lf(2.5f));
        System.out.println("wide:ld " + (int) ld(3.5));
        System.out.println("wide:mix " + (int) (jl(1L) + (long) lf(1f) + (long) ld(2.0)));
        System.out.println("wide:chain " + (int) chain());
    }

    static long jl(long v) {
        return v * 2;
    }

    static float lf(float v) {
        return v + 1.0f;
    }

    static double ld(double v) {
        return v * 3.0;
    }

    static double chain() {
        return ld(lf(1.0f)) + jl(2L);
    }
}
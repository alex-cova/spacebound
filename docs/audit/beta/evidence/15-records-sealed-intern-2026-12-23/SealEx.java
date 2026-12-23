public class SealEx {
    static abstract sealed class Base permits SubA, SubB {}
    static final class SubA extends Base { int v() { return 1; } }
    static final class SubB extends Base { int v() { return 2; } }
    public static void main(String[] args) {
        System.out.println("ex=" + describe(new SubA()) + describe(new SubB()));
        System.out.println("inst=" + (new SubA() instanceof Base));
        Runnable r = () -> {
            record Local(int q) {}
            System.out.println("local=" + new Local(7) + " hc=" + new Local(7).hashCode());
        };
        r.run();
    }
    static String describe(Base b) {
        return switch (b) {
            case SubA a -> "A" + a.v();
            case SubB x -> "B" + x.v();
        };
    }
}

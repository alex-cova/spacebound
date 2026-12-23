public class ConcatFloat {
    public static void main(String[] args) {
        float f = 1.0f / 3.0f;
        System.out.println("f=" + f);
        double d = 1.0 / 3.0;
        System.out.println("d=" + d);
        double nan = 0.0 / 0.0;
        System.out.println("nan=" + nan);
        System.out.println("nan2=" + nan + " tail");
    }
}

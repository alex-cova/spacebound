public class FloatDivPrint {
    public static void main(String[] args) {
        float f = 1.0f / 3.0f;
        System.out.println("f=" + f);
        double d = 1.0 / 3.0;
        System.out.println("d=" + d);
        System.out.println("nanConcat=" + ("nan=" + (0.0 / 0.0) + " isNaN=" + ((0.0 / 0.0) != (0.0 / 0.0))));
    }
}

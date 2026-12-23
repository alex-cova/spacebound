public class PrintDouble {
    public static void main(String[] args) {
        System.out.println("d=" + 1.5);
        System.out.println("inf=" + (1.0 / 0.0));
        System.out.println("ninf=" + (-1.0 / 0.0));
        System.out.println("nan=" + (0.0 / 0.0));
        System.out.println("f=" + 1.5f);
        System.out.println("fnan=" + (0.0f / 0.0f));
    }
}

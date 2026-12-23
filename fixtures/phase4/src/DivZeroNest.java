public class DivZeroNest {
    public static int f(int x, int y) {
        return x % y;
    }

    public static void main(String[] args) {
        System.out.println(f(1, 0));
    }
}

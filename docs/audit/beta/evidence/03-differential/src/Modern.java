public class Modern {
    record Point(int x, int y) {}
    enum Color { RED, GREEN }
    sealed interface Shape permits Circle, Square {}
    record Circle(int r) implements Shape {}
    record Square(int s) implements Shape {}

    public static void main(String[] args) {
        Point p = new Point(2, 3);
        System.out.println("rec=" + p + " x=" + p.x() + " eq=" + p.equals(new Point(2, 3)));
        System.out.println("enum=" + Color.GREEN + " ord=" + Color.GREEN.ordinal());
        System.out.println("sw=" + area(new Circle(2)));
        System.out.println("sw2=" + area(new Square(3)));
        java.util.function.IntUnaryOperator op = x -> x + 1;
        System.out.println("lam=" + op.applyAsInt(4));
        java.util.function.IntUnaryOperator mr = Modern::twice;
        System.out.println("mref=" + mr.applyAsInt(4));
        String n = "q";
        System.out.println("concat=" + ("a" + 1 + n));
    }

    static int twice(int x) { return x * 2; }

    static String area(Shape s) {
        return switch (s) {
            case Circle c -> "c" + c.r();
            case Square q -> "s" + q.s();
        };
    }
}

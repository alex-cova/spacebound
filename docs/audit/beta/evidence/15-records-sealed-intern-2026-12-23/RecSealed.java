public class RecSealed {
    record Point(int x, int y) {}
    sealed interface Shape permits Circle, Square {}
    record Circle(int r) implements Shape {}
    record Square(int s) implements Shape {}
    public static void main(String[] args) {
        Point p = new Point(2, 3);
        System.out.println("rec=" + p + " x=" + p.x() + " eq=" + p.equals(new Point(2, 3)) + " hc=" + (p.hashCode() == new Point(2, 3).hashCode()));
        System.out.println("sw=" + area(new Circle(2)));
        System.out.println("sw2=" + area(new Square(3)));
        Shape s = new Circle(5);
        if (s instanceof Circle c) System.out.println("inst=c" + c.r());
    }
    static String area(Shape s) {
        return switch (s) {
            case Circle c -> "c" + c.r();
            case Square q -> "s" + q.s();
        };
    }
}

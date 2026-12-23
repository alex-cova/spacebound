public class RecPat2 {
    record Point(int x, int y) {}
    record Line(Point a, Point b) {}
    static String describe(Object o) {
        return switch (o) {
            case Line(Point(int x1, int y1), Point(int x2, int y2)) -> "l" + x1 + y1 + x2 + y2;
            case Point(int x, int y) when x > 0 -> "pos" + x;
            case Point(int x, int y) -> "neg" + x;
            case null -> "n";
            default -> "d";
        };
    }
    public static void main(String[] a) {
        System.out.println(describe(new Line(new Point(1, 2), new Point(3, 4))));
        System.out.println(describe(new Point(5, 6)));
        System.out.println(describe(new Point(-1, 2)));
        System.out.println(describe(null));
        System.out.println(describe("s"));
    }
}

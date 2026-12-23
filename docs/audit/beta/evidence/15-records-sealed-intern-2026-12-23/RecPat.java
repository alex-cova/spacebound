public class RecPat {
    record Point(int x, int y) {}
    static String describe(Object o) {
        return switch (o) {
            case Point(int x, int y) -> "p" + x + y;
            case null -> "n";
            default -> "d";
        };
    }
    public static void main(String[] a) { System.out.println(describe(new Point(1, 2))); }
}

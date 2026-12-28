/** Small records that do not escape the method that makes them. */
public final class BenchRecords {
    record Point(int x, int y) {
        Point plus(Point o) { return new Point(x + o.x, y + o.y); }
    }

    public static void main(String[] args) {
        long sum = 0;
        for (int i = 0; i < 30_000_000; i++) {
            Point p = new Point(i, 1).plus(new Point(2, i));
            sum += p.x() + p.y();
        }
        System.out.println(sum);
        System.gc();
    }
}

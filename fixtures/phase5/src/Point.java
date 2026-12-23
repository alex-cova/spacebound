public class Point {
    public int x;
    public int y;
    static int count;

    public Point(int x, int y) {
        this.x = x;
        this.y = y;
        count = count + 1;
    }

    public int sum() {
        return x + y;
    }

    public String toString() {
        return "(" + x + "," + y + ")";
    }

    public static int count() {
        return count;
    }
}

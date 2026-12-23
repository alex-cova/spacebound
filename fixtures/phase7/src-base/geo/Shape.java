package geo;

public abstract class Shape {
    public int tag;
    public static int count;

    static {
        count = 7;
    }

    public abstract int area();

    public String describe() {
        return "area=" + area();
    }

    public static int base() {
        return 41;
    }
}

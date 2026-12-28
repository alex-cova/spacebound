package shapes;

public class Circle extends Shape {
    public final double radius;

    public Circle(double radius) { this.radius = radius; }

    public Circle() { this(1); }

    public Circle(String radius) { this(Double.parseDouble(radius)); }

    @Override public String name() { return "circle"; }

    @Override public double area() { return 3 * radius * radius; }

    @Override public Circle copy() { return new Circle(radius); }

    public static Circle of(int size) { return new Circle(size); }
}

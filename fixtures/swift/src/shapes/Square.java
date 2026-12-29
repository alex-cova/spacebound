package shapes;

public class Square extends Shape {
    public final int side;

    public Square(int side) {
        if (side < 0) throw new BadSize(side);
        this.side = side;
    }

    @Override public String name() { return "square"; }

    @Override public double area() { return side * side; }
}

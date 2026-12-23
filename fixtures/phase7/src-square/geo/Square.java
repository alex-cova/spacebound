package geo;

public class Square extends Shape {
    public int side;

    public Square(int side) {
        this.side = side;
        this.tag = 1;
    }

    public int area() {
        return side * side;
    }

    public int diag() {
        Point p = new Point(side, side);
        return p.sum();
    }
}

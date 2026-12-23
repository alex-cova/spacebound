public class Square extends Shape {
    int side;

    public Square(int side) {
        this.side = side;
    }

    public String name() {
        return "square";
    }

    public int sides() {
        return 4;
    }

    public int area() {
        return side * side;
    }

    public String kind() {
        return "square-kind";
    }
}

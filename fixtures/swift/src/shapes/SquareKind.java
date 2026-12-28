package shapes;

public class SquareKind {
    public String made = "none";

    public SquareKind() { }

    public SquareKind(Square square) { made = "square"; }

    public String kind(Square square) { return "square"; }
}

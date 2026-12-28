package shapes;

/** Has overloads that take more than those of the superclass. */
public class AnyKind extends SquareKind {
    public AnyKind() { }

    public AnyKind(Shape shape) { made = "shape"; }

    public String kind(Shape shape) { return "shape"; }
}

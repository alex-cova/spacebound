public abstract class Shape {
    public String name() {
        return "shape";
    }

    public int sides() {
        return 0;
    }

    public String describe() {
        return name() + " has " + sides() + " sides";
    }

    public abstract String kind();
}

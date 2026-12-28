package shapes;

public class BadSize extends IllegalArgumentException {
    private final int size;

    public BadSize(int size) {
        super("bad size " + size);
        this.size = size;
    }

    public int size() { return size; }
}

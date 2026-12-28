package stock;

public class Store {
    private final int size;

    public Store() {
        size = 3;
    }

    @Override
    public String toString() {
        return "store of " + size;
    }
}

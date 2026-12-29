package adv;
public interface Adder {
    int add(int a, int b);
    String label(String s);
    default int twice(int x) { return add(x, x); }
}

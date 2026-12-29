package adv;
public class Box<T> {
    private T value;
    public Box() { }
    public Box(T value) { this.value = value; }
    public T get() { return value; }
    public void set(T value) { this.value = value; }
    public static <T> T id(T value) { return value; }
}

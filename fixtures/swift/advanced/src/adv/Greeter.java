package adv;
public class Greeter {
    private final String prefix;
    public Greeter(String prefix) { this.prefix = prefix; }
    public String greet(String name) { return prefix + name; }
    public int count(int value) { return value; }
    public final String fixed() { return "fixed"; }
}

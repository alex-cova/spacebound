// sb-flags: --reflection=app
// Class.forName of a class that no code names except through the string, in the
// default reflection mode (minimal). ForNameOnlyApp and ForNameOnlyFull are the same
// program built with --reflection=app and --reflection=full.
public class ForNameOnlyApp {
    public static void main(String[] args) throws Exception {
        System.out.println("before");
        Class<?> c = Class.forName("ForNameOnlyAppTarget");
        System.out.println("got " + c.getName());
        System.out.println("instance " + c.getDeclaredConstructor().newInstance());
    }
}
class ForNameOnlyAppTarget {
    static { System.out.println("ForNameOnlyAppTarget.<clinit>"); }
    public ForNameOnlyAppTarget() { }
    public String toString() { return "target"; }
}

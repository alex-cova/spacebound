// sb-flags: --reflection=full
// Class.forName of a class that no code names except through the string, in the
// default reflection mode (minimal). ForNameOnlyApp and ForNameOnlyFull are the same
// program built with --reflection=app and --reflection=full.
public class ForNameOnlyFull {
    public static void main(String[] args) throws Exception {
        System.out.println("before");
        Class<?> c = Class.forName("ForNameOnlyFullTarget");
        System.out.println("got " + c.getName());
        System.out.println("instance " + c.getDeclaredConstructor().newInstance());
    }
}
class ForNameOnlyFullTarget {
    static { System.out.println("ForNameOnlyFullTarget.<clinit>"); }
    public ForNameOnlyFullTarget() { }
    public String toString() { return "target"; }
}

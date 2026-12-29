// Class.forName of a class that no code names except through the string, in the
// default reflection mode (minimal). ForNameOnlyApp and ForNameOnlyFull are the same
// program built with --reflection=app and --reflection=full.
public class ForNameOnly {
    public static void main(String[] args) throws Exception {
        System.out.println("before");
        Class<?> c = Class.forName("ForNameOnlyTarget");
        System.out.println("got " + c.getName());
        System.out.println("instance " + c.getDeclaredConstructor().newInstance());
    }
}
class ForNameOnlyTarget {
    static { System.out.println("ForNameOnlyTarget.<clinit>"); }
    public ForNameOnlyTarget() { }
    public String toString() { return "target"; }
}

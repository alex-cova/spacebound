// Class.forName("X") must load and initialize X even when no other code names X.
public class ForNameInit {
    public static void main(String[] args) throws Exception {
        System.out.println("before");
        Class<?> c = Class.forName("ForNameInitTarget");
        System.out.println("got " + c.getName());
    }
}
class ForNameInitTarget {
    static { System.out.println("ForNameInitTarget.<clinit>"); }
}

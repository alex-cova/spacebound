/** Calls `equals` and `hashCode` through an abstract class that has neither. */
public class InheritedEquals {
    abstract static class Base {}

    static class Leaf extends Base {}

    public static void main(String[] args) {
        Base leaf = new Leaf();
        Object same = leaf;
        System.out.println(leaf.equals(same) + " " + leaf.equals("leaf") + " " + same.equals(null));
        System.out.println(leaf.equals(new Leaf()));
        System.out.println(leaf.hashCode() == same.hashCode());
        System.out.println(leaf.toString().equals(same.toString()));
    }
}

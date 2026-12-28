package one;

/** The files of a class were named with an underscore for each slash, so this one and <code>one_two.Leaf</code> had the same. */
public class two_Leaf {
    public static void main(String[] args) {
        System.out.println(two_Leaf.class.getName() + " " + one_two.Leaf.name());
    }
}

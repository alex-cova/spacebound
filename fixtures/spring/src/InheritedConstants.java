/** Constants of interfaces, named through classes below them. */
public class InheritedConstants {
    interface Root {
        Object EMPTY = make("Root.EMPTY");
        int SIZE = Integer.parseInt("7");
    }

    interface Middle extends Root {}

    interface Side {
        String NAME = make("Side.NAME");
    }

    abstract static class Base implements Middle, Side {}

    static class Leaf extends Base {
        final Object value = EMPTY;

        int size() {
            return SIZE;
        }
    }

    static String make(String text) {
        System.out.println("make " + text);
        return text;
    }

    public static void main(String[] args) {
        Leaf leaf = new Leaf();
        System.out.println(leaf.value + " " + leaf.size());
        System.out.println(Leaf.NAME + " " + Base.SIZE);
    }
}

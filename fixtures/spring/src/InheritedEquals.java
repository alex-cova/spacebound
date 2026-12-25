/** Calls `equals` and `hashCode` through an abstract class that has neither, and those of `Object` by `super`. */
public class InheritedEquals {
    abstract static class Base {}

    static class Leaf extends Base {}

    static class Own extends Base {
        final int id;

        Own(int id) { this.id = id; }

        @Override
        public boolean equals(Object other) { return super.equals(other) || other instanceof Own o && o.id == id; }

        @Override
        public int hashCode() { return super.hashCode() == System.identityHashCode(this) ? id : -1; }

        @Override
        public String toString() { return "Own " + super.toString(); }
    }

    static class Final {
        @Override
        public final boolean equals(Object other) { return super.equals(other); }

        @Override
        public final int hashCode() { return 255; }
    }

    public static void main(String[] args) {
        Object own = new Own(4095);
        System.out.println(own + " " + own.equals(new Own(4095)) + " " + own.equals(new Own(1)) + " " + own.hashCode());
        System.out.println(new Final() + " " + new Final().equals(new Final()));
        Base leaf = new Leaf();
        Object same = leaf;
        System.out.println(leaf.equals(same) + " " + leaf.equals("leaf") + " " + same.equals(null));
        System.out.println(leaf.equals(new Leaf()));
        System.out.println(leaf.hashCode() == same.hashCode());
        System.out.println(leaf.toString().equals(same.toString()));
    }
}

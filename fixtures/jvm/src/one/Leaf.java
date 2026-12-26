package one;

import java.util.function.Function;

/** In the package of `Base` again: its `packaged` overrides the one of `Base` and not the one of `Middle`. */
public class Leaf extends two.Middle {
    String packaged() {
        return "Leaf.packaged";
    }

    @Override
    public String opened(int number) {
        return "Leaf.opened " + number;
    }

    static String hidden() {
        return "Leaf.hidden";
    }

    public static void main(String[] args) {
        Function<Base, String> reference = Base::packaged;
        for (Base base : new Base[] {new Base(), new two.Middle(), new Leaf(), new two.Last()}) {
            System.out.println(base.getClass().getName() + ": " + base.all());
            System.out.println("  " + Base.callPackaged(base) + " " + reference.apply(base));
            if (base instanceof two.Middle middle) {
                System.out.println("  " + middle.own());
            }
            if (base instanceof Leaf leaf) {
                System.out.println("  " + leaf.packaged() + " " + hidden());
            }
        }
    }
}

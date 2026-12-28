/** Interfaces and classes whose private and static methods share a name with an inherited one. */
public class HiddenMethods {
    interface Shown { default String m() { return "Shown.m"; } default String n(int i) { return "Shown.n" + i; } String open(); }
    interface Hidden { private String m() { return "Hidden.m"; } static String n(int i) { return "Hidden.n" + i; } default String own() { return m() + n(1); } }
    interface First extends Shown, Hidden { }
    interface Last extends Hidden, Shown { }
    interface Again extends First, Last { @Override default String n(int i) { return "Again.n" + i; } private String open(int i) { return "Again.open" + i; } default String self() { return open(2) + open(); } }
    interface Deep extends Hidden, Again { }

    static class Made implements First { public String open() { return "Made.open"; } @Override public String m() { return "Made.m"; } }
    static class Plain implements Last { public String open() { return "Plain.open"; } }
    static class Both implements Deep { public String open() { return "Both.open"; } }

    static class Base { private String p() { return "Base.p"; } String own() { return p(); } static String q(int i) { return "Base.q" + i; } }
    interface P { default String p() { return "P.p"; } }
    static class Derived extends Base implements P { }
    static class Lower extends Derived { public String p() { return "Lower.p"; } }

    static String all(First f) { return f.m() + ' ' + f.n(3) + ' ' + f.open() + ' ' + f.own(); }
    static String all(Last l) { return l.m() + ' ' + l.n(4) + ' ' + l.open() + ' ' + l.own(); }

    public static void main(String[] args) {
        System.out.println(all((First) new Made()));
        System.out.println(all(new Plain()));
        System.out.println(all((First) new Both()));
        System.out.println(all((Last) new Both()));
        Deep d = new Both();
        System.out.println(d.m() + ' ' + d.n(5) + ' ' + d.self() + ' ' + d.own());
        java.util.function.Function<First, String> f = First::m;
        java.util.function.Function<Deep, String> g = Deep::self;
        System.out.println(f.apply(new Both()) + ' ' + g.apply(d));
        System.out.println(((P) new Derived()).p() + ' ' + new Derived().own() + ' ' + ((P) new Lower()).p() + ' ' + new Lower().own());
        for (Class<?> c : new Class<?>[] {First.class, Last.class, Deep.class, Both.class})
            try { System.out.println(c.getSimpleName() + ' ' + c.getMethod("m").getDeclaringClass().getSimpleName() + ' ' + c.getMethod("n", int.class).getDeclaringClass().getSimpleName()); }
            catch (NoSuchMethodException e) { System.out.println(e.getMessage()); }
    }
}

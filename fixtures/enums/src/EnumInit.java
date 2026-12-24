/** Enum.valueOf(type, name) runs the initializer of an enum nothing else touched. */
public class EnumInit {
    enum Lazy {
        P("p"),
        Q("q");

        final String tag;

        static { System.out.println("Lazy initialized"); }

        Lazy(String tag) { this.tag = tag; }
    }

    enum Broken {
        ONLY;

        static { fail(); }

        static void fail() { throw new IllegalStateException("broken enum"); }
    }

    enum TokenOnly { M, N }

    static <T extends Enum<T>> T parse(Class<T> type, String name) {
        return Enum.valueOf(type, name);
    }

    public static void main(String[] args) {
        System.out.println("start");
        Lazy q = parse(Lazy.class, "Q");
        System.out.println(q.tag + " " + q.ordinal() + " " + (q == Lazy.Q));
        try {
            parse(Broken.class, null);
        } catch (ExceptionInInitializerError e) {
            System.out.println(e.getCause().getMessage());
        }
        try {
            parse(Lazy.class, null);
        } catch (NullPointerException e) {
            System.out.println(e.getMessage());
        }
        System.out.println(TokenOnly.class.isEnum());
    }
}

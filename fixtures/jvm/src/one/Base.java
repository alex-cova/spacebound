package one;

/** Its package-private methods are not overridden by a class of another package. */
public class Base {
    public String name = "Base.name";

    static String hidden() {
        return "Base.hidden";
    }

    String packaged() {
        return "Base.packaged";
    }

    String opened(int number) {
        return "Base.opened " + number;
    }

    protected String guarded() {
        return "Base.guarded";
    }

    private String secret() {
        return "Base.secret";
    }

    public String all() {
        return packaged() + " " + opened(1) + " " + guarded() + " " + secret() + " " + hidden() + " " + name;
    }

    public static String callPackaged(Base base) {
        return base.packaged();
    }
}

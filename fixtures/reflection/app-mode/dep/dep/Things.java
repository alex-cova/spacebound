package dep;

public final class Things {
    public static Object byInstance() {
        return new ByInstance();
    }

    public static Object child() {
        return new Child();
    }
}

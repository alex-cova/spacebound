import java.util.*;

public class NewInstance {
    public static class Plain { int n = 7; public String toString() { return "plain " + n; } }
    static class Hidden { private Hidden() {} }
    public static abstract class Half { public Half() {} }
    public static class NeedsText { public NeedsText(String s) {} }
    public static class Fails { public Fails() throws Exception { throw new java.io.IOException("no luck"); } }
    interface Shape {}

    @SuppressWarnings("deprecation")
    static void make(Class<?> type) {
        try {
            System.out.println(type.getSimpleName() + " " + type.newInstance());
        } catch (Throwable t) {
            System.out.println(type.getSimpleName() + " " + t.getClass().getName() + " " + t.getMessage()
                    + " / " + (t.getCause() == null ? null : t.getCause().getClass().getName()));
        }
    }

    public static void main(String[] args) {
        make(Plain.class);
        make(Half.class);
        make(NeedsText.class);
        make(Fails.class);
        make(ArrayList.class);
        System.out.println(new Hidden() != null);
        Map<String, Integer> sizes = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        sizes.put("Content-Length", 1);
        sizes.put("content-length", 2);
        sizes.put("Accept", 3);
        System.out.println(sizes + " " + sizes.get("ACCEPT"));
        List<String> names = new ArrayList<>(List.of("b", "A", "c", "B", "a"));
        names.sort(String.CASE_INSENSITIVE_ORDER);
        System.out.println(names);
        names.sort(String.CASE_INSENSITIVE_ORDER.reversed());
        System.out.println(names);
        System.out.println(String.CASE_INSENSITIVE_ORDER == String.CASE_INSENSITIVE_ORDER);
    }
}

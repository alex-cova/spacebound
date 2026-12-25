public class FwClassQueryCanonical {
    public static class Nested {}

    public static void main(String[] a) {
        // The canonical name of a nested class has a dot for each `$`.
        System.out.println(Nested.class.getCanonicalName());
    }
}

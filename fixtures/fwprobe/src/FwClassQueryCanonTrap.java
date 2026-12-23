public class FwClassQueryCanonTrap {
    public static class Nested {}

    public static void main(String[] a) {
        // Nested canonical names need InnerClasses data: loud, never silent.
        System.out.println(Nested.class.getCanonicalName());
    }
}

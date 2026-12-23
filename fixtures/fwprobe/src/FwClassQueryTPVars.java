public class FwClassQueryTPVars {
    public static class Box<T> {}

    public static void main(String[] a) {
        // Generic signatures need the Signature attribute: loud, never silent.
        System.out.println(Box.class.getTypeParameters().length);
    }
}

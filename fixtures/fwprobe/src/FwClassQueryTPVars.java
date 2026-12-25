public class FwClassQueryTPVars {
    public static class Box<T> {}

    public static void main(String[] a) {
        System.out.println(Box.class.getTypeParameters().length);
    }
}

public class ObjectsEq {
    public static void main(String[] args) {
        System.out.println("bothNull=" + java.util.Objects.equals(null, null));
        System.out.println("oneNull=" + java.util.Objects.equals("a", null));
        System.out.println("eq=" + java.util.Objects.equals("a", new String("a")));
        System.out.println("neq=" + java.util.Objects.equals("a", "b"));
    }
}

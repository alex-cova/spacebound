public class ObjectsEqLit {
    public static void main(String[] args) {
        System.out.println("bothNull=" + java.util.Objects.equals(null, null));
        System.out.println("oneNull=" + java.util.Objects.equals("a", null));
        String b = "a";
        System.out.println("eq=" + java.util.Objects.equals("a", b));
        System.out.println("neq=" + java.util.Objects.equals("a", "b"));
        String n1 = new String(new char[] {'a'});
        String n2 = new String(new char[] {'a'});
        System.out.println("newEq=" + n1.equals(n2));
        System.out.println("newIdent=" + (n1 == n2));
        System.out.println("litIdent=" + (n1 == "a"));
    }
}

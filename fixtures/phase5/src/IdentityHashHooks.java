public class IdentityHashHooks {
    public static void main(String[] args) {
        System.out.println(System.identityHashCode(null));
        String s = "hello";
        System.out.println(s.hashCode());
        System.out.println(System.identityHashCode(s) == s.hashCode());
        Object a = new Object();
        Object b = new Object();
        System.out.println(System.identityHashCode(a) == System.identityHashCode(b));
        System.out.println(System.identityHashCode(a) == System.identityHashCode(a));
        String t = s + "";
        System.out.println(System.identityHashCode(s) == System.identityHashCode(t));
        System.out.println(s.equals(t));
    }
}
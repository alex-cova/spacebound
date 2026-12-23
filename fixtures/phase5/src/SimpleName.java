/// Class.getSimpleName on class tokens: builtin, nested, local, anonymous, arrays.
public class SimpleName {
    static class Nested {}

    static class C2 {}

    public static void main(String[] args) {
        System.out.println(new IndexOutOfBoundsException("m").getClass().getSimpleName());
        System.out.println("".getClass().getSimpleName());
        System.out.println(int[].class.getSimpleName());
        System.out.println(String[][].class.getSimpleName());
        System.out.println(new Nested().getClass().getSimpleName());
        System.out.println(new C2().getClass().getSimpleName());
        class Local {}
        System.out.println(new Local().getClass().getSimpleName());
        System.out.println("anon=[" + new Object() {}.getClass().getSimpleName() + "]");
    }
}

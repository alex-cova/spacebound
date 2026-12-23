public class NullCheck {
    static Object nothing() {
        return null;
    }

    public static void main(String[] args) {
        Object o = nothing();
        Object p = o;
        if (o == null) {
            System.out.println(1);
        } else {
            System.out.println(0);
        }
        if (o != null) {
            System.out.println(1);
        } else {
            System.out.println(0);
        }
        if (o == p) {
            System.out.println(1);
        } else {
            System.out.println(0);
        }
        if (o != p) {
            System.out.println(1);
        } else {
            System.out.println(0);
        }
    }
}

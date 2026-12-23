public class ErrHooks {
    public static void main(String[] args) {
        try {
            throw new Error("boom");
        } catch (Error e) {
            System.out.println(e);
        }
        try {
            throw new ArrayIndexOutOfBoundsException(3);
        } catch (ArrayIndexOutOfBoundsException e) {
            System.out.println(e);
        }
        try {
            throw new ArrayIndexOutOfBoundsException(-1);
        } catch (ArrayIndexOutOfBoundsException e) {
            System.out.println(e);
        }
        try {
            throw new AssertionError((Object) "trusted");
        } catch (AssertionError e) {
            System.out.println(e);
        }
        try {
            throw new AssertionError((Object) null);
        } catch (AssertionError e) {
            System.out.println(e);
        }
        try {
            throw new AssertionError(3);
        } catch (AssertionError e) {
            System.out.println(e);
        }
        try {
            throw new AssertionError(-2);
        } catch (AssertionError e) {
            System.out.println(e);
        }
        try {
            throw new AssertionError(0);
        } catch (AssertionError e) {
            System.out.println(e);
        }
    }
}

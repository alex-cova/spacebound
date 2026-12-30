// String.getChars with a destination range that does not fit throws
// StringIndexOutOfBoundsException on the JVM, so a catch of that type gets it.
public class StringGetCharsException {
    public static void main(String[] args) {
        char[] dst = new char[2];
        try {
            "abc".getChars(0, 3, dst, 0);
        } catch (StringIndexOutOfBoundsException e) {
            System.out.println("caught " + e.getClass().getSimpleName() + ": " + e.getMessage());
        }
        try {
            "abc".getChars(0, 1, dst, -1);
        } catch (IndexOutOfBoundsException e) {
            System.out.println("caught " + e.getClass().getSimpleName() + ": " + e.getMessage());
        }
        System.out.println("end");
    }
}

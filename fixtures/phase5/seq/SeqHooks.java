import java.lang.Appendable;
import java.lang.CharSequence;
import java.lang.StringIndexOutOfBoundsException;

/// Parity for the String and StringBuilder hooks Formatter calls.
public class SeqHooks {
    public static void main(String[] args) throws Exception {
        StringBuilder sb = new StringBuilder();
        sb.append((CharSequence) null);
        sb.append((CharSequence) "x");
        sb.append((CharSequence) new StringBuilder("yz"));
        sb.repeat((int) '0', 3);
        System.out.println(sb.toString());
        System.out.println(sb.length());
        System.out.println((int) sb.charAt(0));
        CharSequence cs = sb;
        System.out.println(cs.length());
        System.out.println((int) cs.charAt(0));
        StringBuilder built = new StringBuilder();
        Appendable ap = built;
        ap.append((CharSequence) "Q");
        ap.append('!');
        System.out.println(built.toString());
        System.out.println("ab".repeat(3));
        System.out.println("ab".repeat(0).length());
        System.out.println("ab".repeat(1).equals("ab"));
        try {
            "ab".repeat(-1);
            System.out.println("missing");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        try {
            new StringBuilder().repeat((int) '0', -2);
            System.out.println("missing");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        try {
            new StringBuilder("ab").charAt(9);
            System.out.println("missing");
        } catch (StringIndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }
        try {
            new StringBuilder().repeat(0x110000, 1);
            System.out.println("missing");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        StringBuilder latin = new StringBuilder();
        latin.repeat(0xE9, 2);
        System.out.println(latin.length());
        System.out.println((int) latin.charAt(0));
        try {
            throw new AssertionError(5L);
        } catch (AssertionError e) {
            System.out.println(e.getMessage());
        }
        try {
            throw new AssertionError(-3L);
        } catch (AssertionError e) {
            System.out.println(e.getMessage());
        }
        String nl = System.lineSeparator();
        System.out.println(nl.length());
        System.out.println((int) nl.charAt(0));
    }
}

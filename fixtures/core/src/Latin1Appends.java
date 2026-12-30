import java.net.URI;
import java.util.regex.Matcher;

/** Text past ASCII that the runtime copies around the characters that it changes. */
public class Latin1Appends {
    public static void main(String[] args) {
        for (String text : new String[] {"été", "é$é\\é", "żółć$", "a\uD83D\uDE00\\b", "ÿ"}) {
            print(Matcher.quoteReplacement(text));
        }
        for (String path : new String[] {"/été%20é", "/%C3%A9é", "/ż%C5%BCż", "/ÿ%41ÿ"}) {
            URI uri = URI.create("http://host" + path + "?q=ü%26ü#ñ%20ñ");
            print(uri.getPath());
            print(uri.getQuery());
            print(uri.getFragment());
        }
        print(URI.create("http://[fe80::1%25en0]/é%20").getHost());
    }

    /** The code units, as the output must not depend on the encoding of the console. */
    private static void print(String text) {
        StringBuilder units = new StringBuilder();
        for (int i = 0; i < text.length(); i++) {
            units.append(Integer.toHexString(text.charAt(i))).append(' ');
        }
        System.out.println(units);
    }
}

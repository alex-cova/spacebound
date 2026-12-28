import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;

/** Text between \\Q and \\E in a class of characters. */
public class QuotedClasses {
    public static void main(String[] args) {
        for (String pattern : List.of("[\\Q.\\E\\p{Nd}]+", "[\\Qa-c]\\E]+", "[\\Qa\\E-c]+", "[^\\Q&&[\\E]+", "[\\Q\\d\\E]+",
                "[\\Q\\Ea]+", "[x\\Q", "[\\E]")) {
            try {
                Matcher matcher = Pattern.compile(pattern).matcher("ab.12-c]&&[\\dx");
                var found = new StringBuilder(pattern);
                while (matcher.find()) {
                    found.append(' ').append(matcher.group());
                }
                System.out.println(found);
            } catch (PatternSyntaxException e) {
                System.out.println(pattern + " " + e.getDescription());
            }
        }
    }
}

import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;

/** Properties and set operations in patterns, characters of two units, and zero characters. */
public class CharacterClasses {
    static final String[] PROPERTIES = {
        "L", "M", "N", "Z", "C", "P", "S", "LC", "LD", "L1", "all", "Lu", "Ll", "Lt", "Lm", "Lo",
        "Mn", "Nd", "Nl", "No", "Zs", "Cc", "Cf", "Co", "Cn", "Cs", "Pd", "Ps", "Pe", "Pc", "Po",
        "Sm", "Sc", "Sk", "So", "Pi", "Pf", "ASCII", "Alnum", "Alpha", "Blank", "Cntrl", "Digit",
        "Graph", "Lower", "Print", "Punct", "Space", "Upper", "XDigit", "javaLowerCase",
        "javaUpperCase", "javaAlphabetic", "javaTitleCase", "javaDigit", "javaDefined",
        "javaLetter", "javaLetterOrDigit", "javaSpaceChar", "javaWhitespace", "javaISOControl",
        "IsAlphabetic", "IsLetter", "IsLowercase", "IsUPPERCASE", "IsTitlecase", "IsWhite_Space",
        "IsWhiteSpace", "IsControl", "IsPunctuation", "IsHex_Digit", "IsAssigned", "IsDigit",
        "IsAlnum", "IsBlank", "IsGraph", "IsPrint", "IsWord", "IsJoin_Control",
        "IsNoncharacter_Code_Point", "IsL", "IsLu", "gc=Lu", "general_category=N", "IsNd", "isL",
        "Letter", "l", "Is", "javaFoo", "gc=", "digit", "", "IsAscii"
    };

    static final String[] CLASSES = {
        "[a[bc]]", "[^a[bc]]", "[a-z&&[^bc]]", "[a-z&&[def]]", "[^a-z&&[def]]",
        "[a-z&&b-y&&c-x]", "[a-z&&[^bc]d]", "[a&b]", "[a&]", "[&&a]", "[a&&]", "[a&&^b]", "[[a]",
        "[[a-c][x-z]&&[b-y]]", "[a-[bc]]", "[\\w&&[^\\d_]]", "[\\p{L}&&[^\\p{Lu}]]", "[]a]",
        "[^]a]", "[[^a-y]&&[a-z]]"
    };

    /** How many characters of a sample match, and a hash of which. */
    static String sample(String regex, int flags) {
        Pattern pattern;
        try {
            pattern = Pattern.compile(regex, flags);
        } catch (PatternSyntaxException e) {
            return "error";
        }
        int count = 0;
        int hash = 0;
        for (int c = 0; c < 0x20000; c += c < 0x500 || c > 0x1D400 && c < 0x1D500 ? 1 : 89) {
            if (c >= 0xD800 && c < 0xE000) {
                continue;
            }
            if (pattern.matcher(Character.toString(c)).matches()) {
                count++;
                hash = hash * 31 + c;
            }
        }
        return count + " " + hash;
    }

    static void show(String text) {
        StringBuilder line = new StringBuilder();
        for (char c : text.toCharArray()) {
            line.append((int) c).append(' ');
        }
        System.out.println(
                text.length() + ": " + line + text.hashCode() + " " + text.indexOf('\0'));
    }

    public static void main(String[] args) {
        int[] flags = {0, Pattern.CASE_INSENSITIVE, Pattern.UNICODE_CHARACTER_CLASS};
        for (String name : PROPERTIES) {
            StringBuilder line = new StringBuilder(name);
            for (int flag : flags) {
                line.append(" | ").append(sample("\\p{" + name + "}", flag));
                line.append(" | ").append(sample("[^\\P{" + name + "}x]", flag));
            }
            System.out.println(line);
        }
        for (String regex : CLASSES) {
            System.out.println(regex + " " + sample(regex, 0) + " " + sample(regex, 2));
        }
        try {
            Pattern.compile("a\\p{Foo}b");
        } catch (PatternSyntaxException e) {
            System.out.println(e.getMessage());
        }
        System.out.println("a\uD83D\uDE00b".replaceAll("[^a]", "-") + "\uD83D\uDE00".replaceAll(".", "-"));

        String text = args.length > 5 ? "" : "ab";
        show(text + "\0");
        show("\0" + text + '\0' + args.length + "\0c" + text);
        show(text.concat("\0"));
        show(new StringBuilder(text).append("\0").append('\0').append("e").toString());
        show("ab\0cd".substring(1, 4).toUpperCase().replace('B', '\0'));
    }
}

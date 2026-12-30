// Every code point through the Character predicates and case mappings, and
// String case operations over all of them. One checksum per operation and per
// 0x10000 plane, then a drill-down of the first plane in 0x1000 blocks.
import java.util.*;
import java.util.function.IntFunction;

public class CharProps {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    static void sweep(String name, IntFunction<Object> f) {
        long total = 0;
        StringBuilder blocks = new StringBuilder();
        long block = 0;
        for (int cp = 0; cp <= Character.MAX_CODE_POINT; cp++) {
            int v = f.apply(cp).hashCode();
            total = total * 31 + v;
            block = block * 31 + v;
            if ((cp & 0xFFF) == 0xFFF) {
                if (cp < 0x20000) blocks.append(Integer.toHexString((int) block)).append(' ');
                block = 0;
            }
        }
        p(name, total);
        p(name + " blocks", blocks.toString().trim());
    }

    public static void main(String[] args) {
        sweep("getType", Character::getType);
        sweep("isLetter", Character::isLetter);
        sweep("isDigit", Character::isDigit);
        sweep("isAlphabetic", Character::isAlphabetic);
        sweep("isUpperCase", Character::isUpperCase);
        sweep("isLowerCase", Character::isLowerCase);
        sweep("isTitleCase", Character::isTitleCase);
        sweep("isWhitespace", Character::isWhitespace);
        sweep("isSpaceChar", Character::isSpaceChar);
        sweep("isJavaIdentifierStart", Character::isJavaIdentifierStart);
        sweep("isJavaIdentifierPart", Character::isJavaIdentifierPart);
        sweep("isUnicodeIdentifierPart", Character::isUnicodeIdentifierPart);
        sweep("isIdeographic", Character::isIdeographic);
        sweep("isMirrored", c -> Character.isMirrored(c));
        sweep("getDirectionality", Character::getDirectionality);
        sweep("toUpperCase", Character::toUpperCase);
        sweep("toLowerCase", Character::toLowerCase);
        sweep("toTitleCase", Character::toTitleCase);
        sweep("getNumericValue", Character::getNumericValue);
        sweep("digit36", c -> Character.digit(c, 36));
        sweep("isEmoji", c -> Character.isEmoji(c) + "" + Character.isEmojiPresentation(c) + Character.isExtendedPictographic(c));
        sweep("UnicodeScript", c -> Character.UnicodeScript.of(c).name());
        sweep("UnicodeBlock", c -> String.valueOf(Character.UnicodeBlock.of(c)));
        sweep("isDefined", Character::isDefined);
        sweep("isISOControl+ignorable", c -> Character.isISOControl(c) + "" + Character.isIdentifierIgnorable(c));
        sweep("String.toUpperCase", c -> Character.isSurrogate((char) c) && c < 0x10000 ? "" : new String(Character.toChars(c)).toUpperCase(Locale.ROOT));
        sweep("String.toLowerCase", c -> Character.isSurrogate((char) c) && c < 0x10000 ? "" : new String(Character.toChars(c)).toLowerCase(Locale.ROOT));
        sweep("String.isBlank+strip+trim", c -> {
            String s = "x" + new String(Character.toChars(c));
            String t = new String(Character.toChars(c)) + "x";
            return new String(Character.toChars(c)).isBlank() + "|" + s.strip().length() + "|" + t.strip().length() + "|" + t.trim().length();
        });
        long ci = 0;
        for (int c = 0; c < 0x10000; c++) {
            String a = String.valueOf((char) c);
            String u = String.valueOf(Character.toUpperCase((char) c));
            String l = String.valueOf(Character.toLowerCase((char) c));
            ci = ci * 31 + (a.equalsIgnoreCase(u) ? 1 : 0) + (a.equalsIgnoreCase(l) ? 2 : 0)
                    + Integer.signum(a.compareToIgnoreCase("k")) * 4 + Integer.signum(String.CASE_INSENSITIVE_ORDER.compare(a, "i")) * 16
                    + (("A" + a).regionMatches(true, 1, u, 0, 1) ? 64 : 0);
        }
        p("ignore-case over BMP", ci);
        long names = 0;
        int named = 0;
        for (int c = 0; c <= Character.MAX_CODE_POINT; c += 97) {
            String n = Character.getName(c);
            names = names * 31 + Objects.hashCode(n);
            if (n != null && named < 40 && c % 7 == 0) {
                named++;
                if (Character.codePointOf(n) != c) p("codePointOf FAIL", c + " " + n);
            }
        }
        p("getName", names + " " + Character.getName(0x41) + " / " + Character.getName(0x1F600) + " / " + Character.getName(0xE000) + " / " + Character.getName(0x4E00));
        p("forDigit", "" + Character.forDigit(35, 36) + (int) Character.forDigit(36, 36) + Character.forDigit(-1, 10) + "|");
        StringBuilder sb = new StringBuilder();
        for (char c : "aZ0_ $€ß\u0130\u01c5\u00b5".toCharArray()) {
            sb.append((int) c).append(':').append(Character.isLetterOrDigit(c)).append(',').append((int) Character.toUpperCase(c)).append(',').append((int) Character.toLowerCase(c)).append(' ');
        }
        p("sample", sb.toString().trim());
    }
}

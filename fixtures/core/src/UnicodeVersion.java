import java.util.Locale;

/** What <code>Character</code> and case mapping answer, which newer versions of Unicode change. */
public class UnicodeVersion {
    public static void main(String[] args) {
        long[] sums = new long[11];
        for (int c = 0; c <= Character.MAX_CODE_POINT; c++) {
            int[] answers = {
                Character.getType(c), Character.toUpperCase(c), Character.toLowerCase(c), Character.toTitleCase(c),
                Character.isUpperCase(c) ? 1 : 0, Character.isLowerCase(c) ? 1 : 0,
                Character.isJavaIdentifierStart(c) ? 1 : 0, Character.isJavaIdentifierPart(c) ? 1 : 0,
                Character.isLetter(c) ? 1 : 0, Character.isDigit(c) ? 1 : 0, Character.digit(c, 10),
            };
            for (int i = 0; i < answers.length; i++) {
                sums[i] = 31 * sums[i] + answers[i];
            }
        }
        for (long sum : sums) {
            System.out.println(sum);
        }
        String text = "\u019b \u0264 \u1c8a \ua7cb";
        System.out.println(text.toUpperCase(Locale.ROOT).chars().boxed().toList());
        System.out.println(text.toLowerCase(Locale.ROOT).chars().boxed().toList());
    }
}

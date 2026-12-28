import java.util.*;
import java.util.regex.*;

/** Regular expressions put together at random, most of them unusual, and some wrong. */
public class RandomPatterns {
    static final String[] ATOMS = {"a", "b", "c", "x", "1", " ", ".", "\\d", "\\D", "\\w", "\\W", "\\s", "\\S", "\\b", "\\B", "^", "$", "\\A", "\\z", "\\Z", "\\G",
        "[ab]", "[^ab]", "[a-c&&[^b]]", "[a-c[x-z]]", "[\\d\\s]", "\\p{L}", "\\p{Lu}", "\\P{L}", "\\p{Alpha}", "\\p{Punct}", "\\p{IsGreek}", "\\p{InGreek}", "\\h", "\\v", "\\R", "\\X",
        "\u00e9", "\u03a3", "\\u0041", "\\x62", "\\t", "\\n", "\\Qa.b\\E", "\\.", "\\x{1F600}", "\\N{WHITE SMILING FACE}", "[[:alpha:]]", "\\cA", "\\0101", "\\e", "\\H", "\\V", "[a-]", "[]a]", "[\\]]", "\\p{javaLowerCase}", "\\p{IsAlphabetic}", "\\p{sc=Latin}"};
    static final String[] QUANT = {"", "", "", "", "*", "+", "?", "*?", "+?", "??", "*+", "++", "?+", "{2}", "{1,2}", "{0,1}?", "{2,}", "{1,3}+"};
    static final String[] INPUTS = {"", "a", "abcabc", "aaaa", "ab ba\nx1", "Abc\r\nxyz", "\u03a3\u03c3\u03c2 \u00e9\u00c9", "a.b a.b", "x\u20281\u0085b", "\ud83d\ude00\u263aa", "11 22 33", "aXbXc", "e\u0301a", "[]-&", "\t \u00a0\u2003b", "\ud83d\ude00\ud83d", "zzzzzzzzab", "\n\n"};
    static final int[] FLAGS = {0, 0, 0, Pattern.CASE_INSENSITIVE, Pattern.CASE_INSENSITIVE | Pattern.UNICODE_CASE, Pattern.MULTILINE, Pattern.DOTALL, Pattern.UNIX_LINES | Pattern.MULTILINE, Pattern.COMMENTS, Pattern.UNICODE_CHARACTER_CLASS, Pattern.LITERAL, Pattern.UNICODE_CASE | Pattern.UNICODE_CHARACTER_CLASS | Pattern.CASE_INSENSITIVE};

    static int groups;
    static String make(Random r, int depth) {
        var out = new StringBuilder();
        int n = 1 + r.nextInt(3);
        for (int i = 0; i < n; i++) {
            int kind = depth == 0 ? 0 : r.nextInt(14);
            String atom;
            if (kind < 7) atom = ATOMS[r.nextInt(ATOMS.length)];
            else if (kind == 7) { groups++; atom = "(" + make(r, depth - 1) + ")"; }
            else if (kind == 8) atom = "(?:" + make(r, depth - 1) + "|" + make(r, depth - 1) + ")";
            else if (kind == 9) atom = "(?" + new String[] {"=", "!", "<=", "<!", ">", "i:", "s-i:", "x:"}[r.nextInt(8)] + make(r, depth - 1) + ")";
            else if (kind == 10) { int g = ++groups; atom = "(?<n" + g + ">" + make(r, depth - 1) + ")" + (r.nextBoolean() ? "\\k<n" + g + ">" : ""); }
            else if (kind == 11) atom = groups > 0 ? "\\" + (1 + r.nextInt(groups)) : "\\1";
            else if (kind == 12) { groups++; atom = "(" + make(r, depth - 1) + "|" + make(r, depth - 1) + "|)"; }
            else atom = new String[] {"(?i)", "(?-i)", "(?m)", "(", ")", "[", "*", "{", "(?<1>a)", "\\", "[b-a]", "(?x) #c\n", "a{2,1}", "\\p{Nope}", "\\k<z>"}[r.nextInt(15)];
            out.append(atom).append(QUANT[r.nextInt(QUANT.length)]);
        }
        return out.toString();
    }
    static String show(String s) {
        var out = new StringBuilder();
        for (char c : s.toCharArray()) if (c < 32 || c > 126) out.append(String.format("\\u%04x", (int) c)); else out.append(c);
        return out.toString();
    }
    static String run(Pattern p, String input) {
        var out = new StringBuilder();
        try {
            Matcher m = p.matcher(input);
            out.append(m.matches() ? 'M' : 'm').append(m.hitEnd() ? 'H' : 'h');
            m.reset(); out.append(m.lookingAt() ? 'L' : 'l');
            m.reset();
            for (int i = 0; i < 5 && m.find(); i++) {
                out.append(' ');
                for (int g = 0; g <= m.groupCount(); g++) out.append(m.start(g)).append('-').append(m.end(g)).append(',');
                out.append(m.hitEnd() ? 'H' : 'h').append(m.requireEnd() ? 'R' : 'r');
            }
            m.reset(); if (input.length() > 2) { m.region(1, input.length() - 1); out.append(m.find() ? " r" + m.start() : " -"); m.useTransparentBounds(true).useAnchoringBounds(false); m.region(1, input.length() - 1); out.append(m.find() ? "t" + m.start() : "-"); }
            out.append(' ').append(show(m.reset().replaceAll("<$0>"))).append(' ').append(p.split(input, -1).length);
        } catch (RuntimeException | StackOverflowError e) { out.append(e.getClass().getSimpleName()).append(' ').append(e.getMessage() == null ? "" : show(e.getMessage())); }
        return out.toString();
    }
    public static void main(String[] args) {
        int from = args.length > 1 ? Integer.parseInt(args[0]) : 0, to = args.length > 1 ? Integer.parseInt(args[1]) : 500;
        for (int seed = from; seed < to; seed++) {
            var r = new Random(seed); groups = 0;
            String text = make(r, 3); int flags = FLAGS[r.nextInt(FLAGS.length)];
            Pattern p;
            try { p = Pattern.compile(text, flags); }
            catch (RuntimeException e) { System.out.println(seed + " " + show(text) + " /" + flags + " " + e.getClass().getSimpleName() + ": " + show(e.getMessage())); continue; }
            var out = new StringBuilder();
            for (int i = 0; i < 4; i++) out.append(" | ").append(run(p, INPUTS[r.nextInt(INPUTS.length)]));
            System.out.println(seed + " " + show(text) + " /" + flags + out);
        }
    }
}

import java.util.*;
import java.util.regex.*;
import java.util.stream.*;

/** Regions, results and replacements of a Matcher, and the Scanner that uses them. */
public class TextSearch {
    static void print(Object o) {
        System.out.println(o);
    }

    static String shown(MatchResult m) {
        try {
            return m.start() + "-" + m.end() + ":" + m.group()
                    + (m.groupCount() > 0 ? "[" + m.group(1) + "@" + m.start(1) + "]" : "") + m.hasMatch();
        } catch (Exception e) {
            return e + "";
        }
    }

    interface Step {
        void run() throws Exception;
    }

    static void attempt(Step step) {
        try {
            step.run();
        } catch (Exception e) {
            print(e);
        }
    }

    public static void main(String[] a) {
        Pattern w = Pattern.compile("(\\w)(\\d+)");
        Matcher m = w.matcher("a1 b22 c333");
        print(m.results().map(TextSearch::shown).toList());
        print(m.replaceAll(x -> x.group(2) + x.group(1)) + " " + m.replaceFirst(x -> "<" + x.group() + ">"));
        print(m.reset().find() + shown(m) + m);
        MatchResult s = m.toMatchResult();
        m.find();
        print(shown(s) + shown(m) + m.hasMatch());
        m.region(3, 6);
        print(m.regionStart() + " " + m.regionEnd() + " " + m.matches() + m.lookingAt() + m.find(0)
                + m.regionEnd() + m);
        attempt(() -> m.region(4, 99));
        attempt(() -> m.region(4, 2));
        attempt(() -> m.region(-1, 2));
        print(m.reset("q9 r8").find() + m.group() + m.pattern() + m.usePattern(Pattern.compile("r")).find()
                + m.start());
        attempt(() -> m.usePattern(null));
        for (String[] t : new String[][] {{"^b", "ab"}, {"b$", "abc"}, {"\\bb", "ab c"}, {"b\\b", "abc"},
                     {"(?<=a)b", "ab"}, {"b(?=c)", "abc"}, {"b(?!c)", "abc"}, {"(?m)^b", "a\nb"},
                     {"\\Ab", "ab"}, {"b\\z", "abc"}, {"b\\Z", "ab\n"}, {"\\Gb", "ab"}, {"b.*", "abcd"}})
            for (int k = 0; k < 4; k++) {
                Matcher x = Pattern.compile(t[0]).matcher(t[1]);
                x.region(1, Math.min(2, t[1].length()));
                x.useAnchoringBounds((k & 1) == 0).useTransparentBounds((k & 2) != 0);
                System.out.print(x.find() + "/" + x.hitEnd() + "/" + x.requireEnd() + x.hasAnchoringBounds()
                        + x.hasTransparentBounds() + " ");
            }
        print("");
        for (String[] t : new String[][] {{"abc", "ab"}, {"abc", "abc"}, {"a+", "aa"}, {"a+?", "aa"},
                     {"a$", "a"}, {"a\\b", "a"}, {"x|ab", "a"}, {"\\d+", "12 "}, {"a\\R", "a\r"},
                     {"a(?!b)", "a"}, {"(a)\\1", "a"}, {"a?", "a"}, {"[ab]{2}", "a"}, {"", "x"}}) {
            Matcher x = Pattern.compile(t[0]).matcher(t[1]);
            System.out.print(x.find() + "" + x.hitEnd() + x.requireEnd() + " " + x.reset().matches()
                    + x.hitEnd() + x.requireEnd() + " " + x.reset().lookingAt() + x.hitEnd() + x.requireEnd()
                    + "; ");
        }
        print("");
        print(Pattern.compile(",").splitAsStream("a,b,,c,,").toList() + " "
                + Pattern.compile(",").splitAsStream("").toList()
                + Stream.of("a1", "b").filter(Pattern.compile("\\d").asPredicate()).toList()
                + Stream.of("a1", "11").filter(Pattern.compile("\\d+").asMatchPredicate()).toList());
        for (int lim : new int[] {0, -1, 1, 2, 3})
            print(Arrays.toString(Pattern.compile("[,;]").splitWithDelimiters("a,b;;c,,", lim))
                    + Arrays.toString("x1y2".splitWithDelimiters("\\d", lim))
                    + Arrays.toString(Pattern.compile("").splitWithDelimiters("ab", lim)));
        Pattern n = Pattern.compile("(?<k>\\w+)=(?<v>\\w*)(z)?");
        print(new TreeMap<>(n.namedGroups()) + " " + new TreeMap<>(n.matcher("a=b").namedGroups()));
        Matcher nm = n.matcher("a=b c=d");
        print(nm.results()
                        .map(x
                                -> x.group("v") + x.start("k") + x.end("k") + x.namedGroups().size()
                                        + x.group(3) + x.start(3))
                        .toList());
        attempt(() -> s.group(7));
        attempt(() -> w.matcher("").toMatchResult().start());
        attempt(() -> w.matcher("x1").replaceAll((java.util.function.Function<MatchResult, String>) null));
        print(w.matcher("").toMatchResult().hasMatch() + " " + w.matcher("").hasMatch() + w.matcher("zz"));
        StringBuilder live = new StringBuilder("a1");
        Matcher lm = w.matcher(live);
        print(lm.find());
        live.append(" b2");
        print(lm.find() + " " + lm.reset().find() + lm.find() + lm.group());
        Scanner sc = new Scanner("12 3.5 word true 99999999999 1e3\nrest of line\n\nlast 0x1F ff");
        print(sc.nextInt() + " " + sc.nextDouble() + " " + sc.next() + sc.nextBoolean() + sc.nextLong() + " "
                + sc.hasNextInt() + sc.hasNextDouble() + sc.nextDouble() + "[" + sc.nextLine() + "]["
                + sc.nextLine() + "][" + sc.nextLine() + "]" + sc.next() + sc.next() + sc.nextInt(16)
                + sc.hasNext());
        attempt(() -> sc.next());
        attempt(() -> new Scanner("x").nextInt());
        Scanner cs = new Scanner("a,b;c").useDelimiter("[,;]");
        List<String> o = new ArrayList<>();
        while (cs.hasNext()) o.add(cs.next());
        print(o + " " + new Scanner("k1 k2 k3").findAll("k(\\d)").map(x -> x.group(1)).toList()
                + new Scanner("aXbX").useDelimiter("X").tokens().toList()
                + new Scanner("ab12").findInLine("\\d+"));
        print(new Scanner(new java.io.ByteArrayInputStream("5\n6 7\n".getBytes()))
                        .tokens()
                        .mapToInt(Integer::parseInt)
                        .sum());
        StringBuilder big = new StringBuilder();
        for (int i = 0; i < 3000; i++) big.append(i).append(i % 7 == 0 ? "\n" : " ");
        Scanner bs = new Scanner(big.toString());
        long sum = 0;
        while (bs.hasNextInt()) sum += bs.nextInt();
        print(sum);
        print(new Scanner("10 20").nextBigInteger() + " " + new Scanner("1.25").nextBigDecimal());
    }
}

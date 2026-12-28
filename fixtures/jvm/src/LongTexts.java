import java.util.*;

/** Positions in long texts of every kind of character, and halves of characters that meet. */
public class LongTexts {
    static final String[] PARTS = {"a", "bc ", "ż", "ó", "日", "本語", "\ud83d\ude00", "\ud83d", "\ude00", "\ud83c\udf0d", "x", "é", "한", "\ued00", "\uffff", "\0", "ab", "  "};
    static long state;

    static int next(int bound) {
        state = state * 6364136223846793005L + 1442695040888963407L;
        return (int) ((state >>> 33) % bound);
    }

    static String text(int parts, int kinds) {
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < parts; i++) b.append(PARTS[next(kinds)]);
        return b.toString();
    }

    static String show(String s) {
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < Math.min(s.length(), 12); i++) b.append(Integer.toHexString(s.charAt(i))).append('.');
        return s.length() + ":" + s.hashCode() + ":" + b;
    }

    static int mix(int h, Object o) {
        return h * 31 + Objects.hashCode(o);
    }

    static int strings(String s, String t) {
        int h = 0;
        char[] units = s.toCharArray();
        for (int i = 0; i < s.length(); i++) if (s.charAt(i) != units[i]) throw new AssertionError(i);
        for (int i = s.length() - 1; i >= 0; i--) if (s.charAt(i) != units[i]) throw new AssertionError(i);
        for (int k = 0; k < 60; k++) {
            int a = next(s.length() + 1), b = a + next(s.length() - a + 1);
            String part = s.substring(a, b), piece = s.substring(a, Math.min(s.length(), a + next(4)));
            if (!part.equals(new String(units, a, b - a))) throw new AssertionError(a + " " + b);
            if (!(s.substring(0, a) + part + s.substring(b)).equals(s)) throw new AssertionError(a + " " + b);
            h = mix(h, part);
            if (a < s.length()) h = mix(h, (int) s.charAt(a) + s.codePointAt(a) + s.offsetByCodePoints(a, next(1 + s.codePointCount(a, s.length()))));
            h = mix(h, s.indexOf(piece, next(s.length() + 1)) + " " + s.lastIndexOf(piece, next(s.length() + 1)) + " " + s.indexOf(piece) + " " + s.lastIndexOf(piece));
            h = mix(h, s.startsWith(piece, a) + " " + s.startsWith(piece, next(s.length() + 1)) + s.endsWith(piece) + s.contains(piece));
            int c = piece.isEmpty() ? 'q' : piece.codePointAt(0);
            h = mix(h, s.indexOf(c, a) + " " + s.lastIndexOf(c, b) + " " + s.regionMatches(a, t, next(t.length() + 1), next(5)));
            h = mix(h, Integer.signum(part.compareTo(s.substring(b))) + " " + Integer.signum(s.compareTo(s.substring(0, a) + piece)) + part.compareTo(piece));
            if (!piece.isEmpty()) h = mix(h, s.replace(piece, PARTS[next(PARTS.length)]));
            h = mix(h, s.concat(part) + part.repeat(3) + String.join(piece, s, part, t));
            h = mix(h, s.replace(piece, ""));
        }
        h = mix(h, s.trim() + s.strip() + s.toUpperCase(Locale.ROOT));
        return h;
    }

    static int builders(String s) {
        StringBuilder b = new StringBuilder();
        ArrayList<Character> model = new ArrayList<>();
        int h = 0;
        for (int k = 0; k < 400; k++) {
            switch (next(8)) {
                case 0, 1 -> { int a = next(s.length() + 1), e = Math.min(s.length(), a + next(40)); b.append(s, a, e); for (int i = a; i < e; i++) model.add(s.charAt(i)); }
                case 2 -> { char c = PARTS[next(PARTS.length)].charAt(0); b.append(c); model.add(c); }
                case 3 -> { if (b.length() > 0) { int at = next(b.length()); char c = PARTS[next(PARTS.length)].charAt(0); b.setCharAt(at, c); model.set(at, c); } }
                case 4 -> { int n = b.length() - next(Math.min(b.length(), 9) + 1); b.setLength(n); while (model.size() > n) model.remove(model.size() - 1); }
                case 5 -> { int at = next(b.length() + 1); String p = PARTS[next(PARTS.length)]; b.insert(at, p); for (int i = 0; i < p.length(); i++) model.add(at + i, p.charAt(i)); }
                case 6 -> { if (b.length() > 0) { int at = next(b.length()); b.deleteCharAt(at); model.remove(at); } }
                default -> { String p = PARTS[next(PARTS.length)]; b.append(p); for (int i = 0; i < p.length(); i++) model.add(p.charAt(i)); }
            }
            if (b.length() != model.size()) throw new AssertionError(k + " length");
            for (int j = 0; j < 5 && b.length() > 0; j++) { int at = next(b.length()); if (b.charAt(at) != model.get(at)) throw new AssertionError(k + " " + at); }
            if (k % 20 == 0) {
                char[] all = new char[model.size()];
                for (int i = 0; i < all.length; i++) all[i] = model.get(i);
                if (!b.toString().equals(new String(all))) throw new AssertionError(k + " text");
                if (all.length > 3) { int a = next(all.length), e = a + next(all.length - a + 1); if (!b.substring(a, e).equals(new String(all, a, e - a))) throw new AssertionError(k + " part"); }
            }
            h = mix(h, b.toString());
        }
        return h;
    }

    static String of(int... units) {
        StringBuilder b = new StringBuilder();
        for (int u : units) b.append((char) u);
        return b.toString();
    }

    static void halves() {
        String high = of(0xD83D), low = of(0xDE00), whole = of(0xD83D, 0xDE00);
        String[] made = {high.concat(low), high + low, String.join("", high, low), new StringBuilder(high).append(low).toString(),
            new StringBuilder(low).insert(0, high).toString(), new String(new char[]{0xD83D, 0xDE00}), "\ud83d-\ude00".replace("-", ""),
            new StringBuilder("\ud83d-\ude00").deleteCharAt(1).toString(), String.join("", List.of(high, low)), (low + high).repeat(2).substring(1, 3),
            new StringBuilder().append(new char[]{'x', 0xD83D}).append(new char[]{0xDE00}).substring(1)};
        for (int i = 0; i < made.length; i++) {
            String t = made[i];
            System.out.println(i + " " + t.equals(whole) + " " + (t.hashCode() == whole.hashCode()) + " " + t.length() + " " + t.compareTo(whole)
                + " " + (t.intern() == whole.intern()) + " " + Map.of(whole, 1).get(t));
        }
        System.out.println(whole.indexOf(high) + " " + whole.indexOf(low) + " " + whole.lastIndexOf(low) + " " + whole.startsWith(high)
            + " " + whole.endsWith(low) + " " + whole.contains(low) + " " + show(whole.replace(high, "a")) + " " + (high + "x").compareTo(whole));
    }

    /** What takes the square of the length would need minutes here. */
    static void large() {
        String s = "zażółć 日本 \ud83d\ude00 ".repeat(20000);
        long sum = 0;
        for (int i = 0; i < s.length(); i++) sum = sum * 31 + s.charAt(i);
        for (int i = s.length() - 1; i >= 0; i--) sum = sum * 31 + s.charAt(i);
        for (int i = 0, at = 0; i < s.length(); i++, at = (at + 77777) % s.length()) sum = sum * 31 + s.charAt(at);
        int count = 0;
        for (int at = s.indexOf("日本"); at >= 0; at = s.indexOf("日本", at + 1)) count++;
        for (int at = s.lastIndexOf("ż"); at > 0; at = s.lastIndexOf("ż", at - 1)) count++;
        for (int i = 0; i + 7 < s.length(); i += 7) sum = sum * 31 + s.substring(i, i + 7).hashCode();
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < s.length(); i++) { b.append(s.charAt(i)); sum += b.charAt(b.length() / 2) + b.charAt(b.length() - 1); }
        for (int i = 0; i < 50000; i++) { b.append("ż,"); b.setLength(b.length() - 1); }
        for (int i = 0; i < 30000; i++) { b.insert(0, "ab").insert(i, 'ó').deleteCharAt(1); b.setCharAt(i, 'x'); b.replace(5, 6, "日"); }
        System.out.println(sum + " " + count + " " + show(b.toString()) + " " + s.split(" ").length + " " + s.replace("ż", "z").length());
    }

    public static void main(String[] args) {
        halves();
        for (int round = 0; round < 60; round++) {
            state = round * 1000003L + 17;
            int kinds = round % 3 == 0 ? 7 : PARTS.length;
            String s = text(1 + next(round % 2 == 0 ? 40 : 400), kinds), t = text(1 + next(60), kinds);
            System.out.println(round + " " + show(s) + " " + strings(s, t) + " " + builders(s + t));
        }
        large();
    }
}

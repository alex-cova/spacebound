/** Concatenation: each kind of value, special characters in the literals, and who is asked for its text when. */
public class Concats {
    record Loud(String name) { public String toString() { System.out.println("toString " + name); return name; } }
    static class Failing { public String toString() { throw new IllegalStateException("no text"); } }
    static class Nothing { public String toString() { return null; } }
    public static void main(String[] args) {
        Loud a = new Loud("a"), b = new Loud("b"), c = new Loud("c");
        System.out.println("" + a + b + c);
        int i = 7; long l = Long.MIN_VALUE; char ch = 'é'; boolean z = true; double d = 1e21, e = -0.0; float f = 0.1f; Object n = null; String s = null;
        System.out.println("i" + i + "l" + l + "c" + ch + "z" + z + "d" + d + e + "f" + f + n + s + new Nothing());
        String x = "x" + args.length;
        String odd = "\u0001<" + x + ">\u0002|" + i;
        System.out.println(odd.length() + " " + (int) odd.charAt(0) + " " + odd.substring(1, 5) + " " + (int) odd.charAt(5));
        String zero = "\0" + i + "\0"; System.out.println(zero.length() + " " + (int) zero.charAt(0));
        try { System.out.println("" + a + new Failing() + b); } catch (IllegalStateException t) { System.out.println(t); }
        System.out.println(Integer.MIN_VALUE + "," + i + (char) 0xd83d + (char) 0xde00 + (byte) -1 + (short) 300);
        // Numbers of every length, and texts longer than the 255 bytes that a recipe has in one piece.
        for (long k = 1; k > 0 && k < Long.MAX_VALUE / 10; k *= 10) System.out.println("n" + (k - 1) + "," + k + "," + -k + "," + (int) k + "," + 7 * k);
        System.out.println(Long.MIN_VALUE + "" + Long.MAX_VALUE + Integer.MAX_VALUE + 99 + 100 + 0 + -1 + -10);
        String wide = i + "%1$s".repeat(0) + "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" + x + "éüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéüéü" + i;
        System.out.println(wide + " " + wide.length() + " " + wide.hashCode());
        // Halves of a character that meet, or don't, and lengths that count both.
        String high = "a\ud83d", low = "\ude00b";
        for (String half : new String[] {high + low, low + high, high + i + low, high + (char) 0xde00, "" + high + null, high + ""})
            System.out.println(half.length() + " " + half.hashCode() + " " + half.codePointCount(0, half.length()) + " " + (half + "é").length());
        // A hash that is kept has to be that of this text, and equal texts have the same.
        String key = "key" + i, same = new StringBuilder("key").append(i).toString(), none = "" + "".trim();
        for (int k = 0; k < 2; k++) System.out.println(key.hashCode() + " " + same.hashCode() + " " + none.hashCode() + " " + (key + k).hashCode() + " " + ("f5a5a608" + "").hashCode());
    }
}

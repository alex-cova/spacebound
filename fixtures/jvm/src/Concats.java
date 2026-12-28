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
    }
}

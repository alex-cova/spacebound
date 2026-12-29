// StringBuilder/StringBuffer: insert, reverse with surrogate pairs, deleteCharAt,
// delete, replace, setLength (truncate and pad with \0), setCharAt, capacity growth
// rule, ensureCapacity/trimToSize, appendCodePoint, append of every type and of
// subranges, index exceptions and their messages, compareTo, chars, and identity.
public class Builders {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    interface Action { Object run() throws Throwable; }
    static void t(String label, Action a) {
        try { p(label, a.run()); } catch (Throwable e) { p(label, e.toString()); }
    }

    public static void main(String[] args) {
        StringBuilder sb = new StringBuilder("hello");
        sb.insert(0, "[").insert(sb.length(), ']').insert(3, 42).insert(1, 1.5f).insert(2, true).insert(0, (Object) null).insert(0, new char[]{'x', 'y'});
        p("insert", sb);
        p("reverse ascii", new StringBuilder("abc").reverse());
        p("reverse surrogates", Integer.toHexString(new StringBuilder("a\uD83D\uDE00b").reverse().codePointAt(1)) + " " + new StringBuilder("a\uD83D\uDE00b").reverse().length() + " " + new StringBuilder("\uDE00\uD83D").reverse().codePointAt(0));
        p("reverse lone", (int) new StringBuilder("x\uD83D").reverse().charAt(0));
        StringBuilder d = new StringBuilder("0123456789");
        d.deleteCharAt(0).deleteCharAt(d.length() - 1).delete(2, 4).delete(5, 100);
        p("delete", d);
        StringBuilder r = new StringBuilder("abcdef");
        r.replace(1, 3, "XYZW").replace(0, 0, "<").replace(r.length(), 100, ">");
        p("replace", r);
        StringBuilder sl = new StringBuilder("truncate me");
        sl.setLength(5);
        p("setLength shrink", "[" + sl + "]");
        sl.setLength(8);
        p("setLength grow", sl.length() + " " + (int) sl.charAt(6) + " " + sl.toString().replace('\0', '0'));
        sl.setCharAt(5, '!');
        p("setCharAt", sl.toString().replace('\0', '0'));
        StringBuilder cap = new StringBuilder();
        StringBuilder capStr = new StringBuilder("abc");
        StringBuilder capN = new StringBuilder(5);
        p("capacity", cap.capacity() + " " + capStr.capacity() + " " + capN.capacity());
        for (int i = 0; i < 17; i++) cap.append('x');
        p("capacity after 17", cap.capacity() + " " + cap.length());
        cap.ensureCapacity(100);
        p("ensureCapacity 100", cap.capacity());
        cap.trimToSize();
        p("trimToSize", cap.capacity());
        StringBuilder cp = new StringBuilder();
        cp.appendCodePoint(0x1F600).appendCodePoint('A').append('\u00e9');
        p("appendCodePoint", cp.length() + " " + cp.codePointCount(0, cp.length()) + " " + cp.codePointAt(0) + " " + cp.indexOf("A") + " " + cp.lastIndexOf("é"));
        StringBuilder all = new StringBuilder();
        all.append(true).append('c').append(1).append(2L).append(1.5f).append(2.5).append((String) null).append((Object) null).append((StringBuilder) null).append(new char[]{'q'}).append(new char[]{'a', 'b', 'c'}, 1, 2).append("xyz", 1, 2).append((CharSequence) "cs").append(-0.0f).append(Long.MIN_VALUE).append(Double.MIN_VALUE).append((short) 7).append((byte) -1);
        p("append all", all);
        t("deleteCharAt bad", () -> new StringBuilder("ab").deleteCharAt(2));
        t("delete bad", () -> new StringBuilder("ab").delete(3, 4));
        t("delete start>end", () -> new StringBuilder("abc").delete(2, 1));
        t("insert bad", () -> new StringBuilder("ab").insert(3, "x"));
        t("insert char bad", () -> new StringBuilder("ab").insert(-1, 'x'));
        t("charAt bad", () -> new StringBuilder("ab").charAt(2));
        t("setCharAt bad", () -> { new StringBuilder("ab").setCharAt(5, 'x'); return "?"; });
        t("setLength negative", () -> { new StringBuilder("ab").setLength(-1); return "?"; });
        t("substring bad", () -> new StringBuilder("abc").substring(2, 1));
        t("replace bad", () -> new StringBuilder("abc").replace(4, 5, "x"));
        t("append range bad", () -> new StringBuilder().append("abc", 2, 5));
        t("append char[] range bad", () -> new StringBuilder().append(new char[2], 1, 5));
        t("negative capacity", () -> new StringBuilder(-1));
        t("null String ctor", () -> new StringBuilder((String) null));
        p("substring/subSequence", new StringBuilder("abcdef").substring(2) + " " + new StringBuilder("abcdef").substring(1, 3) + " " + new StringBuilder("abcdef").subSequence(0, 2));
        p("indexOf", new StringBuilder("abcabc").indexOf("c") + " " + new StringBuilder("abcabc").indexOf("c", 3) + " " + new StringBuilder("abcabc").lastIndexOf("a") + " " + new StringBuilder("abcabc").lastIndexOf("a", 2) + " " + new StringBuilder("abc").indexOf("zz"));
        p("compareTo", new StringBuilder("abc").compareTo(new StringBuilder("abd")) + " " + new StringBuilder("b").compareTo(new StringBuilder("a")) + " " + new StringBuilder("abc").compareTo(new StringBuilder("abc")));
        p("chars", new StringBuilder("hi😀").chars().count() + " " + new StringBuilder("hi😀").codePoints().count());
        StringBuilder same = new StringBuilder("s");
        p("toString new each time", (same.toString() != same.toString()) + " " + same.toString().equals(same.toString()) + " " + (same.append("x") == same));
        p("equals is identity", new StringBuilder("a").equals(new StringBuilder("a")) + " " + same.equals(same));
        StringBuffer buf = new StringBuffer("buf");
        buf.append(1).insert(0, '>').reverse().setLength(4);
        p("StringBuffer", buf + " " + buf.capacity() + " " + buf.length());
        StringBuilder loop = new StringBuilder();
        for (int i = 0; i < 1000; i++) { loop.append(i % 10); if (loop.length() > 50) loop.delete(0, 10); }
        p("builder loop", loop + " " + loop.length());
        StringBuilder big = new StringBuilder();
        for (int i = 0; i < 100000; i++) big.append('z');
        big.setCharAt(50000, 'a');
        p("big builder", big.length() + " " + big.indexOf("a") + " " + big.toString().hashCode());
        StringBuilder grow = new StringBuilder(0);
        for (int i = 0; i < 5; i++) { grow.append("abc"); grow.capacity(); }
        p("grow from 0", grow.capacity() + " " + grow);
        StringBuilder ins = new StringBuilder("ac");
        ins.insert(1, "b", 0, 1).insert(0, 3.0).insert(0, 'z').insert(0, 9L).insert(0, (CharSequence) null);
        p("insert variants", ins);
    }
}

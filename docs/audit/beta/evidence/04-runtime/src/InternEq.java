public class InternEq {
    public static void main(String[] args) {
        String a = "hello";
        String b = "hello";
        String c = "hel" + "lo";
        String d = new StringBuilder("hello").toString();
        System.out.println("litLit=" + (a == b));
        System.out.println("litConcat=" + (a == c));
        System.out.println("litBuilder=" + (a == d));
        System.out.println("eq=" + a.equals(d));
        Object o1 = new Object();
        Object o2 = new Object();
        System.out.println("idSame=" + (System.identityHashCode(o1) == System.identityHashCode(o1)));
        System.out.println("idDiffLikely=" + (System.identityHashCode(o1) != System.identityHashCode(o2)));
        System.out.println("hash=" + a.hashCode() + "," + d.hashCode());
    }
}

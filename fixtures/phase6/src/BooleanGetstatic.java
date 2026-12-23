/** Boxed `Boolean.TRUE` / `FALSE` without loading `java.lang.Boolean`. */
public final class BooleanGetstatic {
    public static void main(String[] args) {
        boolean t = java.lang.Boolean.TRUE;
        boolean f = java.lang.Boolean.FALSE;
        System.out.println(t && !f ? "boolean-ok" : "fail");
        System.out.println(java.lang.Boolean.TRUE == java.lang.Boolean.TRUE ? "same" : "diff");
    }
}
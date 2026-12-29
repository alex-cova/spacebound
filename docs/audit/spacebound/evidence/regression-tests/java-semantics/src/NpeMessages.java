// Helpful NullPointerException messages (JEP 358, default on in JDK 21) for every
// bytecode that can throw an implicit NPE. Compiled without -g, so the JVM names
// locals <localN>; NpeMessagesG is the same program compiled with -g.
import java.util.*;

public class NpeMessages {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    interface Action { void run() throws Throwable; }
    static void t(String label, Action a) {
        try { a.run(); p(label, "no exception"); } catch (NullPointerException e) { p(label, e.getMessage()); } catch (Throwable e) { p(label, "other " + e); }
    }
    static class Node {
        Node next; int val; String name; int[] arr; Object[] objs; Integer boxed; long lv;
        static Node make() { return null; }
        Node get() { return next; }
        int sum(int a, long b, String c) { return 0; }
    }
    enum Color { RED, GREEN }
    static Node staticNode;
    static Integer boxedStatic;
    Integer boxedField;
    int[] arrField;

    static int fieldRead(Node n) { return n.val; }
    static void fieldWrite(Node n) { n.val = 1; }
    static Node invoke(Node n) { return n.get(); }
    static int chained(Node n) { return n.next.val; }
    static int chained3(Node n) { return n.next.next.val; }
    static int callChain(Node n) { return n.get().get().val; }
    static int fromReturn() { return Node.make().val; }
    static int arrayField(Node n) { return n.arr[0]; }
    static void storeObj(Object[] objs) { objs[0] = "x"; }
    static int length(int[] a) { return a.length; }
    static void throwIt(RuntimeException e) { throw e; }
    static void sync(Object o) { synchronized (o) { p("in sync", "?"); } }
    static int unbox(Integer i) { return i; }
    static int unboxStatic() { return boxedStatic; }
    int unboxField() { return boxedField; }
    int arrFieldLen() { return arrField.length; }
    static int stringSwitch(String s) { switch (s) { case "a": return 1; case "b": return 2; default: return 0; } }
    static int enumSwitch(Color c) { switch (c) { case RED: return 1; default: return 0; } }
    static int iterate(List<String> l) { int n = 0; for (String s : l) n++; return n; }
    static int iterateArray(String[] a) { int n = 0; for (String s : a) n++; return n; }
    static int nested2(int[][] a) { return a[0][0]; }
    static String indexed(Node[] a, int i) { return a[i].name; }
    static int strLen(Node n) { return n.name.length(); }
    static void compound(Node n) { n.val += 1; }
    static void incr(Node n) { n.lv++; }
    static Object mapGet(Map<String, String> m) { return m.get("k"); }
    static void runIt(Runnable r) { r.run(); }
    static int argsCall(Node n) { return n.sum(1, 2L, "s"); }
    static int staticChain() { return staticNode.next.val; }
    static int twoLocals(Node a, Node b) { return a.val + b.val; }
    static int localVar() { Node local = make(); int k = 3; return local.val + k; }
    static Node make() { return null; }
    static int arrayOfArrayIndexVar(int[][] a, int i) { return a[i][i]; }
    static int ternary(Node a, boolean f) { return (f ? a : a.next).val; }
    static char charAt(String s) { return s.charAt(0); }
    static int stringLen(String s) { return s.length(); }
    static void storeLong(long[] a) { a[1] = 5L; }
    static void storeByte(byte[] a) { a[1] = 5; }
    static void storeBool(boolean[] a) { a[1] = true; }
    static void storeChar(char[] a) { a[1] = 'c'; }
    static void storeShort(short[] a) { a[1] = 5; }
    static void storeFloat(float[] a) { a[1] = 5f; }
    static void storeDouble(double[] a) { a[1] = 5; }
    static long loadLong(long[] a) { return a[1]; }
    static int loadByte(byte[] a) { return a[1]; }
    static boolean loadBool(boolean[] a) { return a[1]; }
    static char loadChar(char[] a) { return a[1]; }
    static Object loadObj(Object[] a) { return a[1]; }
    static int lambdaCapture(String s) { java.util.function.IntSupplier sup = () -> s.length(); return sup.getAsInt(); }
    static int methodRef(String s) { java.util.function.IntSupplier sup = s::length; return sup.getAsInt(); }
    static String concatField(Node n) { return "v" + n.name; }
    static int instanceofCast(Object o) { return ((Node) o).val; }
    static String toStr(Object o) { return o.toString(); }
    static boolean eq(Object o) { return o.equals("x"); }
    static int hash(Object o) { return o.hashCode(); }
    static Class<?> cls(Object o) { return o.getClass(); }

    public static void main(String[] args) {
        Node empty = new Node();
        t("field read", () -> fieldRead(null));
        t("field write", () -> fieldWrite(null));
        t("invoke", () -> invoke(null));
        t("chained", () -> chained(empty));
        t("chained3", () -> { Node n = new Node(); n.next = new Node(); chained3(n); });
        t("call chain", () -> callChain(empty));
        t("from return", () -> fromReturn());
        t("array field", () -> arrayField(empty));
        t("store obj", () -> storeObj(null));
        t("length", () -> length(null));
        t("throw null", () -> throwIt(null));
        t("synchronized", () -> sync(null));
        t("unbox param", () -> unbox(null));
        t("unbox static", () -> unboxStatic());
        t("unbox field", () -> new NpeMessages().unboxField());
        t("array field length", () -> new NpeMessages().arrFieldLen());
        t("string switch", () -> stringSwitch(null));
        t("enum switch", () -> enumSwitch(null));
        t("foreach list", () -> iterate(null));
        t("foreach array", () -> iterateArray(null));
        t("nested array", () -> nested2(new int[1][]));
        t("indexed", () -> indexed(new Node[2], 1));
        t("string length via field", () -> strLen(empty));
        t("compound", () -> compound(null));
        t("long incr", () -> incr(null));
        t("map get", () -> mapGet(null));
        t("interface call", () -> runIt(null));
        t("args call", () -> argsCall(null));
        t("static chain", () -> staticChain());
        t("two locals", () -> twoLocals(empty, null));
        t("local var", () -> localVar());
        t("array of array var index", () -> arrayOfArrayIndexVar(new int[2][], 1));
        t("ternary", () -> ternary(empty, false));
        t("charAt", () -> charAt(null));
        t("String.length", () -> stringLen(null));
        t("store long", () -> storeLong(null));
        t("store byte", () -> storeByte(null));
        t("store boolean", () -> storeBool(null));
        t("store char", () -> storeChar(null));
        t("store short", () -> storeShort(null));
        t("store float", () -> storeFloat(null));
        t("store double", () -> storeDouble(null));
        t("load long", () -> loadLong(null));
        t("load byte", () -> loadByte(null));
        t("load boolean", () -> loadBool(null));
        t("load char", () -> loadChar(null));
        t("load obj", () -> loadObj(null));
        t("lambda capture", () -> lambdaCapture(null));
        t("method ref bound", () -> methodRef(null));
        t("concat field", () -> concatField(null));
        t("checkcast then field", () -> instanceofCast(null));
        t("toString", () -> toStr(null));
        t("equals", () -> eq(null));
        t("hashCode", () -> hash(null));
        t("getClass", () -> cls(null));
        t("explicit new NPE", () -> { throw new NullPointerException(); });
        t("explicit NPE msg", () -> { throw new NullPointerException("mine"); });
        t("requireNonNull", () -> Objects.requireNonNull(null));
        t("requireNonNull msg", () -> Objects.requireNonNull(null, "must not be null"));
        t("String.valueOf(char[]) null", () -> String.valueOf((char[]) null));
        t("List.of null", () -> List.of("a", null));
        t("Map.of null", () -> Map.of("a", null));
        t("HashMap merge null", () -> new HashMap<String, String>().merge("k", null, (a, b) -> a));
        t("Optional.of null", () -> Optional.of(null));
        t("TreeMap null key", () -> new TreeMap<String, String>().put(null, "v"));
        t("String.concat null", () -> "a".concat(null));
        t("StringBuilder append null char[]", () -> new StringBuilder().append((char[]) null));
        t("Integer.parseInt null", () -> Integer.parseInt(null));
        t("str switch on field", () -> { Node n = new Node(); switch (n.name) { case "x": break; default: break; } });
        NullPointerException direct = new NullPointerException();
        p("explicit getMessage twice", direct.getMessage() + " " + direct.getMessage());
        try { fieldRead(null); } catch (NullPointerException e) {
            p("message stable", e.getMessage().equals(e.getMessage()) + " " + e.toString().startsWith("java.lang.NullPointerException: Cannot read field"));
            p("localized", e.getLocalizedMessage());
        }
    }
}

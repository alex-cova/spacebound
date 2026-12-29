// Object defaults and Class metadata: Object.toString/hashCode/equals consistency
// (no raw hash is printed), getName/getSimpleName/getTypeName/getCanonicalName for
// nested, inner, anonymous, local and array classes, class predicates, superclass and
// interfaces, and clone() of arrays and Cloneable objects.
import java.util.*;

public class ObjClass {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    static class Nested { class Inner { class Deepest { } } }
    interface Marker { }
    static class Point implements Cloneable, Marker {
        int x, y;
        int[] data = {1, 2, 3};
        List<String> list = new ArrayList<>(List.of("a"));
        Point(int x, int y) { this.x = x; this.y = y; }
        @Override public Point clone() {
            try { return (Point) super.clone(); } catch (CloneNotSupportedException e) { throw new AssertionError(e); }
        }
    }
    static class NotCloneable {
        Object tryClone() throws CloneNotSupportedException { return super.clone(); }
    }
    static class Sub extends Point { String tag = "sub"; Sub() { super(9, 9); } }
    enum Color { RED, GREEN { @Override public String toString() { return "green!"; } } }
    record Pair(int a, String b) { }

    public static void main(String[] args) throws Exception {
        Object o = new Object();
        Nested n = new Nested();
        Object[] samples = {o, n, new Point(1, 2), new StringBuilder("x").reverse() == null ? null : new ArrayList<>()};
        for (Object s : samples) {
            String expected = s.getClass().getName() + "@" + Integer.toHexString(s.hashCode());
            p("toString default " + s.getClass().getName(), s instanceof ArrayList ? s.toString() : String.valueOf(s.toString().equals(expected)));
            p("hash stable " + s.getClass().getName(), (s.hashCode() == s.hashCode()) + " " + (s.hashCode() == System.identityHashCode(s)) + " " + s.equals(s) + " " + s.equals(new Object()) + " " + s.equals(null));
        }
        p("identityHashCode null", System.identityHashCode(null));
        String str = "abc";
        p("String hash vs identity", (str.hashCode() == 96354) + " " + Objects.hashCode(null) + " " + Objects.hash(1, "a", null) + " " + Arrays.hashCode(new int[]{1, 2}) + " " + List.of(1, 2).hashCode() + " " + "".hashCode() + " " + Boolean.TRUE.hashCode());

        Object anon = new Object() { public String toString() { return "anon"; } };
        Runnable anonR = new Runnable() { public void run() { } };
        class Local { }
        class LocalChild extends Local implements Marker { }
        Object inner = n.new Inner();
        Object deepest = ((Nested.Inner) inner).new Deepest();
        Class<?>[] classes = {ObjClass.class, Nested.class, Nested.Inner.class, Nested.Inner.Deepest.class, anon.getClass(),
                anonR.getClass(), Local.class, LocalChild.class, int[].class, String[][].class, Nested[].class,
                Local[].class, int.class, void.class, Integer.class, Color.class, Color.GREEN.getClass(), Pair.class,
                Marker.class, Map.Entry.class, deepest.getClass(), Thread.State.class, long[][][].class};
        for (Class<?> c : classes) {
            p("class " + c.getName(), c.getSimpleName() + " | " + c.getTypeName() + " | " + c.getCanonicalName() + " | "
                    + c.isArray() + c.isPrimitive() + c.isInterface() + c.isEnum() + c.isRecord() + c.isAnonymousClass()
                    + c.isLocalClass() + c.isMemberClass() + " | super=" + (c.getSuperclass() == null ? null : c.getSuperclass().getName())
                    + " | comp=" + (c.getComponentType() == null ? null : c.getComponentType().getName())
                    + " | ifaces=" + Arrays.toString(Arrays.stream(c.getInterfaces()).map(Class::getName).toArray())
                    + " | enclosing=" + (c.getEnclosingClass() == null ? null : c.getEnclosingClass().getSimpleName())
                    + " | declaring=" + (c.getDeclaringClass() == null ? null : c.getDeclaringClass().getSimpleName())
                    + " | pkg=" + c.getPackageName() + " | " + c);
        }
        p("array class identity", (new int[0].getClass() == int[].class) + " " + (new String[0][0].getClass() == String[][].class) + " " + (int[].class.getComponentType() == int.class) + " " + (String[].class.arrayType() == String[][].class) + " " + int[].class.componentType());
        p("isInstance", String.class.isInstance("s") + " " + Object[].class.isInstance(new String[0]) + " " + int.class.isInstance(1) + " " + Integer.class.isInstance(1));
        p("isAssignableFrom", Object.class.isAssignableFrom(String.class) + " " + Number.class.isAssignableFrom(Integer.class) + " " + int.class.isAssignableFrom(Integer.class) + " " + Object[].class.isAssignableFrom(int[][].class) + " " + Cloneable.class.isAssignableFrom(int[].class) + " " + Marker.class.isAssignableFrom(LocalChild.class));
        p("modifiers", java.lang.reflect.Modifier.toString(Nested.class.getModifiers()) + " | " + java.lang.reflect.Modifier.toString(Marker.class.getModifiers()) + " | " + java.lang.reflect.Modifier.toString(int[].class.getModifiers()) + " | " + java.lang.reflect.Modifier.toString(Color.class.getModifiers()));
        p("enum class", Color.GREEN.getClass().isEnum() + " " + Color.GREEN.getDeclaringClass().getSimpleName() + " " + Color.GREEN + " " + Color.GREEN.name() + " " + Color.RED.getClass().getSimpleName());

        int[] ia = {1, 2, 3};
        int[] ib = ia.clone();
        ib[0] = 99;
        p("array clone", Arrays.toString(ia) + " " + Arrays.toString(ib) + " " + (ia != ib) + " " + (ia.getClass() == ib.getClass()));
        int[][] m = {{1}, {2}};
        int[][] mc = m.clone();
        mc[0][0] = 42;
        mc[1] = new int[]{7};
        p("2d clone shallow", Arrays.deepToString(m) + " " + Arrays.deepToString(mc) + " " + (m[0] == mc[0]));
        String[] sa = {"a", null};
        Object[] sc = sa.clone();
        p("String[] clone", sc.getClass().getSimpleName() + " " + Arrays.toString(sc));
        char[] empty = new char[0];
        p("empty clone", empty.clone().length + " " + (empty.clone() != empty));
        Point pt = new Point(1, 2);
        Point pc = pt.clone();
        pc.x = 10;
        pc.data[0] = 100;
        pc.list.add("b");
        p("object clone", pt.x + " " + pc.x + " " + pt.data[0] + " " + (pt.data == pc.data) + " " + pt.list + " " + (pc.getClass() == Point.class) + " " + (pc != pt));
        Sub sub = new Sub();
        Point subc = sub.clone();
        p("subclass clone", subc.getClass().getSimpleName() + " " + ((Sub) subc).tag + " " + subc.x);
        try {
            new NotCloneable().tryClone();
            p("not cloneable", "cloned?!");
        } catch (CloneNotSupportedException e) {
            p("not cloneable", e);
        }
        ArrayList<String> al = new ArrayList<>(List.of("x"));
        @SuppressWarnings("unchecked") ArrayList<String> alc = (ArrayList<String>) al.clone();
        alc.add("y");
        p("ArrayList clone", al + " " + alc);
        HashMap<String, Integer> hm = new HashMap<>(Map.of("k", 1));
        @SuppressWarnings("unchecked") HashMap<String, Integer> hmc = (HashMap<String, Integer>) hm.clone();
        hmc.put("k2", 2);
        p("HashMap clone", hm + " " + hmc.size());
        p("record", new Pair(1, "x") + " " + new Pair(1, "x").equals(new Pair(1, "x")) + " " + (new Pair(1, "x").hashCode() == new Pair(1, "x").hashCode()) + " " + new Pair(2, null));
    }
}

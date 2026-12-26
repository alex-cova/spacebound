import java.lang.reflect.*;
/** A type has one class object, whichever way a program gets it. */
public class ClassObjects {
    enum Mode { ON, OFF }
    interface X<A, B> {}
    static class I implements X<Enum, Integer> {}
    static Enum<?> field; 
    static Enum[] method(Number n, Object o, Comparable<?> c, Throwable t, CharSequence s, Record r) { return null; }
    static void same(Object a, Object b) { System.out.println(a + " " + (a == b) + " " + (a.hashCode() == b.hashCode())); }
    public static void main(String[] a) throws Exception {
        ParameterizedType p = (ParameterizedType) I.class.getGenericInterfaces()[0];
        same(p.getActualTypeArguments()[0], Enum.class);
        same(p.getActualTypeArguments()[1], Integer.class);
        same(ClassObjects.class.getDeclaredField("field").getType(), Enum.class);
        Method m = null;
        for (Method x : ClassObjects.class.getDeclaredMethods()) if (x.getName().equals("method")) m = x;
        same(m.getReturnType().getComponentType(), Enum.class);
        same(m.getReturnType(), Enum[].class);
        Class<?>[] t = {Number.class, Object.class, Comparable.class, Throwable.class, CharSequence.class, Record.class};
        for (int i = 0; i < t.length; i++) same(m.getParameterTypes()[i], t[i]);
        same(Class.forName("java.lang.Enum"), Enum.class);
        same(Mode.class.getSuperclass(), Enum.class);
        same(Mode.ON.getDeclaringClass().getSuperclass(), Enum.class);
        same(Mode[].class.getComponentType().getSuperclass(), Enum.class);
    }
}

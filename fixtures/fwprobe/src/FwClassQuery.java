import java.lang.reflect.Modifier;

public class FwClassQuery {
    public interface Iface {}
    public interface Sub extends Iface {}
    public static class Base {}
    public static class Derived extends Base implements Sub {}
    public static class NoIface {}
    public @interface Marker {}

    static void p(String s, Object o) { System.out.println(s + "=" + o); }

    static String join(Class<?>[] cs) {
        StringBuilder sb = new StringBuilder("[");
        for (int i = 0; i < cs.length; i++) {
            if (i > 0) { sb.append(", "); }
            sb.append(cs[i].getName());
        }
        return sb.append("]").toString();
    }

    public static void main(String[] a) {
        p("strArr", String[].class.isArray());
        p("str", String.class.isArray());
        p("primArr", int[].class.isArray());
        p("iface", Iface.class.isInterface());
        p("cls", Derived.class.isInterface());
        p("primIface", int.class.isInterface());
        p("arrIface", String[].class.isInterface());
        p("ann", Marker.class.isAnnotation());
        p("annIface", Marker.class.isInterface());
        p("ifaceAnn", Iface.class.isAnnotation());
        p("prim", int.class.isPrimitive());
        p("voidPrim", void.class.isPrimitive());
        p("strPrim", String.class.isPrimitive());
        p("a1", Iface.class.isAssignableFrom(Derived.class));
        p("a2", Base.class.isAssignableFrom(Derived.class));
        p("a3", Derived.class.isAssignableFrom(Base.class));
        p("a4", Object.class.isAssignableFrom(int[].class));
        p("a5", Cloneable.class.isAssignableFrom(String[].class));
        p("a6", Object[].class.isAssignableFrom(String[].class));
        p("a7", int[].class.isAssignableFrom(int[].class));
        p("a8", int[].class.isAssignableFrom(long[].class));
        p("a9", int.class.isAssignableFrom(int.class));
        p("a10", Integer.class.isAssignableFrom(int.class));
        p("dMod", Integer.toHexString(Derived.class.getModifiers()));
        p("iMod", Integer.toHexString(Iface.class.getModifiers()));
        p("mMod", Integer.toHexString(Marker.class.getModifiers()));
        p("strMod", Integer.toHexString(String.class.getModifiers()));
        p("arrMod", Integer.toHexString(int[].class.getModifiers()));
        p("primMod", Integer.toHexString(int.class.getModifiers()));
        p("modStatic", Modifier.isStatic(Derived.class.getModifiers()));
        p("modPublic", Modifier.isPublic(Derived.class.getModifiers()));
        p("modPrivate", Modifier.isPrivate(Derived.class.getModifiers()));
        p("modIface", Modifier.isInterface(Iface.class.getModifiers()));
        p("modFinal", Modifier.isFinal(String.class.getModifiers()));
        p("modAbs", Modifier.isAbstract(Iface.class.getModifiers()));
        p("dSuper", Derived.class.getSuperclass().getName());
        p("bSuper", Base.class.getSuperclass().getName());
        p("iSuper", Iface.class.getSuperclass());
        p("pSuper", int.class.getSuperclass());
        p("arrSuper", int[].class.getSuperclass().getName());
        p("dIf", join(Derived.class.getInterfaces()));
        p("bIf", join(Base.class.getInterfaces()));
        p("sIf", join(Sub.class.getInterfaces()));
        p("arrIf", join(String[].class.getInterfaces()));
        p("primIf", join(int.class.getInterfaces()));
        p("strArrComp", String[].class.componentType().getName());
        p("intArrComp", int[].class.componentType().getName());
        p("strComp", String.class.componentType());
        p("strArrType", String.class.arrayType().getName());
        p("intArrType", int.class.arrayType().getName());
        p("arrArrType", String[].class.arrayType().getName());
        p("strPkg", String.class.getPackageName());
        p("arrPkg", int[].class.getPackageName());
        p("primPkg", int.class.getPackageName());
        p("strTN", String.class.getTypeName());
        p("intArrTN", int[].class.getTypeName());
        p("strArrTN", String[][].class.getTypeName());
        p("voidTN", void.class.getTypeName());
        p("strCanon", String.class.getCanonicalName());
        p("castOk", String.class.cast("x"));
        p("castNull", String.class.cast(null) == null);
        try { Integer.class.cast("x"); p("castKo", "NO-THROW"); }
        catch (ClassCastException e) { p("castKo", e.getClass().getName()); }
        try { int.class.cast("x"); p("primCast", "NO-THROW"); }
        catch (ClassCastException e) { p("primCast", e.getClass().getName()); }
        try { void.class.arrayType(); p("voidArr", "NO-THROW"); }
        catch (UnsupportedOperationException e) {
            p("voidArr", e.getClass().getName() + "|" + e.getMessage());
        }
        try { String.class.isAssignableFrom(null); p("afn", "NO-THROW"); }
        catch (NullPointerException e) {
            p("afn", e.getClass().getName() + "|" + e.getMessage());
        }
        p("intTP", int.class.getTypeParameters().length);
        p("arrTP", int[].class.getTypeParameters().length);
    }
}

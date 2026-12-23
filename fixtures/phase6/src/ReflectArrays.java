/** `anewarray` on reflection marker types without admitting JDK bodies. */
public final class ReflectArrays {
    public static void main(String[] args) {
        Object m = new java.lang.reflect.Method[0];
        Object c = new java.lang.reflect.Constructor[0];
        Object f = new java.lang.reflect.Field[0];
        Object a = new java.lang.annotation.Annotation[0];
        System.out.println(m != null && c != null && f != null && a != null ? "reflect-arrays-ok" : "fail");
    }
}
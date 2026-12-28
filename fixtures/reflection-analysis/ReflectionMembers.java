import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.Method;

public class ReflectionMembers {
    @Retention(RetentionPolicy.RUNTIME)
    @interface Marker {}

    static class Parent<T> {
        public T get() { return null; }
    }

    static class Target extends Parent<String> {
        static { System.out.println("initialized"); }
        public int value;
        @Marker public String get() { return "value"; }
        public int add(int x) { return value + x; }
        public int add(String x) { return value + x.length(); }
    }

    public static void main(String[] args) throws Exception {
        Class<?> type = Class.forName("ReflectionMembers$Target", false, ReflectionMembers.class.getClassLoader());
        int bridges = 0;
        int overloads = 0;
        for (Method method : type.getDeclaredMethods()) {
            if (method.isBridge() && method.isSynthetic()) bridges++;
            if (method.getName().equals("add")) overloads++;
        }
        System.out.println(bridges + ":" + overloads);
        System.out.println(type.getDeclaredMethod("get").isAnnotationPresent(Marker.class));
        System.out.println(type.getMethod("toString").getDeclaringClass().getName());
        System.out.println(type.getGenericSuperclass().getTypeName());
        Object instance = type.getDeclaredConstructor().newInstance();
        var field = type.getField("value");
        field.setInt(instance, 5);
        System.out.println(field.getInt(instance));
        System.out.println(type.getMethod("add", int.class).invoke(instance, 7));
    }
}

import java.lang.reflect.Constructor;
import java.lang.reflect.Method;
import java.lang.reflect.Parameter;
import java.lang.reflect.TypeVariable;
import java.lang.reflect.WildcardType;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

/** The superclass and the interfaces of classes that every program has. */
public class ParentTypes {
    enum Color { RED }

    public static void main(String[] args) {
        Class<?>[] types = {
            Object.class, Class.class, Comparable.class, Enum.class, Color.class, Module.class, Optional.class, String.class,
            StringBuilder.class, StringBuffer.class, CharSequence.class, Number.class, Integer.class, Boolean.class,
            Character.class, AtomicInteger.class, AtomicLong.class, List.class, Set.class, Map.class, Iterable.class,
            Thread.class, Runnable.class, ClassLoader.class, Runtime.class, Process.class, Package.class, Throwable.class,
            StackTraceElement.class, Record.class, Void.class, Method.class, Constructor.class, Parameter.class,
            TypeVariable.class, WildcardType.class, int.class, int[].class, String[].class,
        };
        for (Class<?> type : types) {
            System.out.println(type.getName() + " " + type.getSuperclass() + " " + Arrays.toString(type.getInterfaces()));
            System.out.println("  " + type.getGenericSuperclass() + " " + Arrays.toString(type.getGenericInterfaces()));
        }
    }
}

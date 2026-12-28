import java.lang.annotation.Annotation;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.time.LocalDate;
import java.util.Arrays;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Optional;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** The members of classes that Spacebound has parts of in C. */
public class MemberLists {
    private static void show(Class<?> type) {
        System.out.println(type);
        list("public", type.getMethods());
        list("constructors", type.getConstructors());
        list("fields", type.getFields());
        System.out.println("  declared " + type.getDeclaredMethods().length + " " + type.getDeclaredConstructors().length);
    }

    private static void list(String title, Object[] members) {
        System.out.println("  " + title);
        Arrays.stream(members).map(MemberLists::text).sorted().forEach(System.out::println);
    }

    private static String text(Object member) {
        if (member instanceof Method method) {
            return "    " + method + annotations(method.getAnnotations());
        }
        if (member instanceof Constructor<?> constructor) {
            return "    " + constructor + annotations(constructor.getAnnotations());
        }
        return "    " + member + annotations(((Field) member).getAnnotations());
    }

    /** Without those of the JDK for itself, whose types are not in the program. */
    private static String annotations(Annotation[] annotations) {
        List<String> texts = Arrays.stream(annotations).map(Annotation::toString)
                .filter(text -> !text.startsWith("@jdk.internal")).toList();
        return texts.isEmpty() ? "" : " " + texts;
    }

    /** The types of the members, also those that nothing else here uses. */
    private static void types(Class<?> type) throws ReflectiveOperationException {
        Set<Class<?>> all = new LinkedHashSet<>();
        for (Method method : type.getMethods()) {
            all.add(method.getReturnType());
            all.addAll(List.of(method.getParameterTypes()));
            all.addAll(List.of(method.getExceptionTypes()));
        }
        all.stream().map(each -> each + " " + Modifier.toString(each.getModifiers()) + " " + each.getSimpleName() + " "
                + each.getSuperclass() + " " + Arrays.toString(each.getInterfaces()) + " " + each.getPackageName() + " "
                + each.getDeclaringClass()).sorted().forEach(System.out::println);
    }

    public static void main(String[] args) throws ReflectiveOperationException {
        List<Class<?>> types = List.of(
                Object.class, String.class, StringBuilder.class, StringBuffer.class, CharSequence.class, Comparable.class,
                Number.class, Integer.class, Long.class, Short.class, Byte.class, Character.class, Boolean.class, Float.class,
                Double.class, Void.class, Enum.class, Class.class, Module.class, Runtime.class, System.class, Thread.class,
                Throwable.class, Exception.class, StackTraceElement.class, Iterable.class, Runnable.class, AutoCloseable.class,
                Method.class, Constructor.class, Field.class, java.lang.reflect.Parameter.class,
                java.lang.reflect.RecordComponent.class, java.lang.reflect.Executable.class, java.lang.reflect.Member.class,
                java.lang.reflect.AnnotatedElement.class, Optional.class, Pattern.class, Matcher.class, int.class, int[].class);
        types.forEach(MemberLists::show);
        types(String.class);
        types(Thread.class);
        types(LocalDate.class);
        String name = args.length == 0 ? "MAX_VALUE" : args[0];
        for (Class<?> type : List.of(Integer.class, Long.class, Short.class, Byte.class, Character.class, Double.class)) {
            System.out.println(type.getField(name).get(null));
        }
    }
}

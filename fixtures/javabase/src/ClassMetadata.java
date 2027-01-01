import java.lang.annotation.Annotation;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.AnnotatedType;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;

/** Class metadata: names, nesting, modifiers, sealed and record types, and reflected members. */
public class ClassMetadata {
    @Retention(RetentionPolicy.RUNTIME)
    @interface Tag {}

    static class Outer {
        class Inner {}

        Object make() {
            class Local {
                class Deep {}
            }
            return new Local();
        }

        Object anon() {
            return new Object() {};
        }
    }

    static class Deeper {}

    sealed interface Shape permits Circle, Square {}

    record Circle(double radius) implements Shape {}

    record Square(double side) implements Shape {}

    @Tag
    static class Marked {}

    public static class PublicNested {
        public static class Deep {}
        private static class Hidden {}
    }

    private static class HiddenNested {}

    static String sorted(Class<?>[] classes) {
        if (classes == null) {
            return "null";
        }
        return Arrays.toString(Arrays.stream(classes).sorted(Comparator.comparing(Class::getName)).toArray(Class<?>[]::new));
    }

    static String names(Object[] values) {
        return Arrays.toString(Arrays.stream(values).map(String::valueOf).sorted().toArray());
    }

    static void types(Class<?> type) {
        TypeAnnotationOutput.superAndInterfaces(type);
    }

    static class NamedElement {}

    static class NestedElement {}

    private static void arrayNamed(String name) {
        try {
            System.out.println(Class.forName(name).getComponentType());
        } catch (ClassNotFoundException e) {
            System.out.println("cnf:" + e.getMessage());
        }
    }

    public static void main(String[] args) throws Exception {
        System.out.println("hidden:" + String.class.isHidden() + " " + ClassMetadata.class.isHidden() + " "
                + int.class.isHidden());
        System.out.println("forName:" + Class.forName("java.lang.String") + " " + Class.forName("[I") + " "
                + Class.forName("ClassMetadata$Outer") + " "
                + Class.forName("ClassMetadata$Outer$Inner", false, ClassMetadata.class.getClassLoader()));
        try {
            Class.forName("no.such.ClassName");
        } catch (ClassNotFoundException e) {
            System.out.println("cnf:" + e.getMessage());
        }
        // An array class needs its elements, which nothing else here names.
        System.out.println(Class.forName("[LClassMetadata$NamedElement;").getComponentType());
        System.out.println(Class.forName("[[LClassMetadata$NestedElement;").getComponentType());
        arrayNamed("[Lno.such.ClassName;");
        arrayNamed("[[Lno.such.ClassName;");
        arrayNamed("[Ljava/lang/String;");
        arrayNamed("[Ljava.lang.String;junk");
        arrayNamed("[II");
        arrayNamed("[Q");
        arrayNamed("[Lint;");
        arrayNamed("[" + "Ljava.lang.String;");
        try {
            Class.forName(null);
        } catch (NullPointerException e) {
            System.out.println("npe");
        }

        Class<?> outer = Outer.class;
        Class<?> inner = Class.forName("ClassMetadata$Outer$Inner");
        Class<?> local = new Outer().make().getClass();
        Class<?> deep = Class.forName("ClassMetadata$Outer$1Local$Deep");
        Class<?> anon = new Outer().anon().getClass();
        for (Class<?> type : new Class<?>[] {outer, inner, local, deep, anon}) {
            System.out.println(type.getName() + "|enclosing=" + type.getEnclosingClass() + "|method="
                    + type.getEnclosingMethod() + "|ctor=" + type.getEnclosingConstructor() + "|decl="
                    + type.getDeclaringClass() + "|simple=" + type.getSimpleName() + "|canonical="
                    + type.getCanonicalName() + "|member=" + type.isMemberClass() + "|local=" + type.isLocalClass()
                    + "|anon=" + type.isAnonymousClass() + "|mods=" + Modifier.toString(type.getModifiers()));
        }
        System.out.println("superAnnotated=" + String.class.getAnnotatedSuperclass().getType() + " "
                + int.class.getAnnotatedSuperclass() + " " + Object.class.getAnnotatedSuperclass() + " "
                + Runnable.class.getAnnotatedSuperclass());
        System.out.println("interfacesAnnotated=" + Arrays.stream(ClassMetadata.class.getAnnotatedInterfaces())
                .map(t -> t.getType().getTypeName()).toList() + " "
                + Arrays.stream(java.util.ArrayList.class.getAnnotatedInterfaces()).map(t -> t.getType().getTypeName()).toList()
                + " " + int.class.getAnnotatedInterfaces().length + " " + Runnable.class.getAnnotatedInterfaces().length);
        System.out.println("permitted=" + sorted(Circle.class.getPermittedSubclasses()) + " "
                + sorted(Shape.class.getPermittedSubclasses()) + " " + String.class.getPermittedSubclasses());
        System.out.println("sealed=" + Shape.class.isSealed() + " " + Circle.class.isSealed() + " "
                + String.class.isSealed());
        System.out.println("record=" + Circle.class.isRecord() + " " + Circle.class.getRecordComponents().length
                + " " + String.class.isRecord() + " " + String.class.getRecordComponents());
        System.out.println("nest=" + Circle.class.getNestHost() + " " + ClassMetadata.class.getNestHost() + " "
                + Circle.class.isNestmateOf(Square.class) + " " + Circle.class.isNestmateOf(String.class));
        System.out.println("nestMembers=" + sorted(Circle.class.getNestMembers()) + " "
                + sorted(ClassMetadata.class.getNestMembers()) + " " + sorted(int.class.getNestMembers()));
        System.out.println("declaredClasses=" + sorted(Outer.class.getDeclaredClasses()));
        System.out.println("declared=" + ClassMetadata.class.getDeclaredMethods().length + " "
                + ClassMetadata.class.getDeclaredFields().length + " "
                + ClassMetadata.class.getDeclaredConstructors().length);
        System.out.println("annotated=" + Marked.class.getAnnotatedSuperclass().getType() + " "
                + Marked.class.getAnnotatedSuperclass().getAnnotations().length + " "
                + Marked.class.getAnnotatedInterfaces().length);
        System.out.println("protectionDomain=" + (String.class.getProtectionDomain() != null) + " "
                + (ClassMetadata.class.getProtectionDomain() != null));
        System.out.println("modifiers=" + Circle.class.getModifiers() + " " + Modifier.toString(Circle.class.getModifiers())
                + " " + ClassMetadata.class.getModifiers());
        for (Class<?> type : new Class<?>[] {ClassMetadata.class, Circle.class, Shape.class, PublicNested.class,
                int.class, int[].class, String.class}) {
            System.out.println("flags=" + type.getName() + " " + type.getModifiers() + " "
                    + new java.util.TreeSet<>(type.accessFlags()));
        }
        System.out.println("classes=" + sorted(ClassMetadata.class.getClasses()) + " "
                + sorted(PublicNested.class.getClasses()) + " " + sorted(String.class.getClasses()));
    }

    /** Keeps the imports for reflection fixtures that also print Class details. */
    static String memberOf(Field field) {
        return field.getName();
    }

    static String methodOf(Method method) {
        return method.getName();
    }

    static String constructorOf(Constructor<?> constructor) {
        return constructor.getName();
    }

    static final class TypeAnnotationOutput {
        static void superAndInterfaces(Class<?> type) {
            AnnotatedType parent = type.getAnnotatedSuperclass();
            List<String> interfaces = new ArrayList<>();
            for (AnnotatedType each : type.getAnnotatedInterfaces()) {
                interfaces.add(each.getType().getTypeName());
            }
            System.out.println(type.getName() + " " + (parent == null ? "none" : parent.getType().getTypeName())
                    + " " + interfaces);
        }
    }
}

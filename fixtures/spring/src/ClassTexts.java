import java.io.Serializable;
import java.security.CodeSource;
import java.security.ProtectionDomain;
import java.util.List;
import java.util.Map;
import java.util.function.Function;

/** Classes written as in their source, and where they come from. */
public class ClassTexts {
    @interface Mark {}
    enum Size { SMALL }
    record Pair<A, B extends Comparable<? super B> & Serializable>(A a, B b) {}
    abstract static class Shape<T extends Number> implements Function<T, List<? extends T>> {}
    sealed interface Part permits Nut {}
    static final class Nut implements Part {}

    public static void main(String[] args) throws Exception {
        Class<?>[] types = {
            ClassTexts.class, Mark.class, Size.class, Pair.class, Shape.class, Part.class, Nut.class, int.class, int[][].class,
            Map.class, Map.Entry[].class, String.class, Pair[].class, void.class,
        };
        for (Class<?> type : types) {
            System.out.println(type.toGenericString());
        }
        ProtectionDomain own = ClassTexts.class.getProtectionDomain();
        CodeSource source = own.getCodeSource();
        System.out.println(source.getLocation().getProtocol() + " " + (source.getCertificates() == null)
            + " " + (own.getClassLoader() == ClassTexts.class.getClassLoader()) + " " + own.getPrincipals().length);
        System.out.println(new java.io.File(source.getLocation().toURI()).exists());
        System.out.println(own == Nut.class.getProtectionDomain());
        ProtectionDomain jdk = String.class.getProtectionDomain();
        System.out.println(jdk.getCodeSource() + " " + jdk.getClassLoader() + " " + (jdk == int.class.getProtectionDomain())
            + " " + jdk.implies(new RuntimePermission("anything")));
    }
}

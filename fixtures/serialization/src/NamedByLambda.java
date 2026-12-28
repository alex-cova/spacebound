import java.io.Serializable;
import java.lang.invoke.SerializedLambda;
import java.util.function.Function;

/** Libraries read the property that a method reference names this way, without a stream. */
public class NamedByLambda {
    interface Property<T, R> extends Function<T, R>, Serializable {}

    record City(String name, int people) {}

    static <T> String nameOf(Property<T, ?> property) throws Exception {
        var method = property.getClass().getDeclaredMethod("writeReplace");
        method.setAccessible(true);
        var lambda = (SerializedLambda) method.invoke(property);
        System.out.println(lambda);
        System.out.println(lambda.getCapturingClass() + " " + lambda.getCapturedArgCount());
        System.out.println(method.toString().replaceAll("Lambda.*\\.", "Lambda."));
        return lambda.getImplClass() + " " + lambda.getImplMethodName();
    }

    public static void main(String[] args) throws Exception {
        String start = "x";
        System.out.println(nameOf(City::name));
        System.out.println(nameOf(City::people));
        System.out.println(nameOf((Property<City, String>) city -> start + city.name()).startsWith("NamedByLambda lambda$main$"));
        try {
            Function<City, String> plain = City::name;
            plain.getClass().getDeclaredMethod("writeReplace");
        } catch (NoSuchMethodException e) {
            System.out.println("none");
        }
    }
}

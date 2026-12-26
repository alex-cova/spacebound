import java.lang.reflect.Method;
import java.lang.reflect.ParameterizedType;
import java.lang.reflect.Type;
import java.util.List;
import java.util.Map;
import java.util.function.Supplier;

/** Types that only a generic signature names. */
public class SignatureTypes {
    interface Shape<T> {
    }

    interface Round<T extends Number> extends Shape<Map<String, T>> {
    }

    static class Outer<T> {
        class Inner<U> {
        }
    }

    List<? extends Round<Integer>> field;

    static void take(Map<String, Round<Integer>> rounds, Supplier<Outer<String>.Inner<Long>[]> inner) {
    }

    static void show(Type type, String indent) {
        System.out.println(indent + type.getTypeName());
        if (type instanceof ParameterizedType generic) {
            for (Type argument : generic.getActualTypeArguments()) {
                show(argument, indent + "  ");
            }
            for (Type parent : ((Class<?>) generic.getRawType()).getGenericInterfaces()) {
                if (generic.getRawType().toString().contains("SignatureTypes")) {
                    show(parent, indent + "  is ");
                }
            }
        }
    }

    public static void main(String[] args) throws Exception {
        for (Method method : SignatureTypes.class.getDeclaredMethods()) {
            if (method.getName().equals("take")) {
                for (Type type : method.getGenericParameterTypes()) {
                    show(type, "");
                }
            }
        }
        show(SignatureTypes.class.getDeclaredField("field").getGenericType(), "");
    }
}

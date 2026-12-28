import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.List;

/** Calls methods of the JDK for interfaces that name its classes, as libraries do that also work with older JDKs. */
public class NamedCalls {
    @Retention(RetentionPolicy.RUNTIME)
    @interface For {
        String value();
    }

    /** The first parameter is the object. */
    @For("java.lang.reflect.Executable")
    interface Executables {
        int getParameterCount(Object executable);

        Object[] getParameters(Object executable);

        boolean isVarArgs(Object executable);
    }

    @For("java.lang.Module")
    interface Modules {
        boolean isNamed(Object module);

        String getName(Object module);
    }

    @For("java.lang.String")
    interface Texts {
        boolean isBlank(Object text);

        String strip(Object text);
    }

    @For("java.time.Year")
    interface Years {
        boolean isLeap(Object year);
    }

    static <T> T calls(Class<T> type) throws ClassNotFoundException {
        Class<?> named = Class.forName(type.getAnnotation(For.class).value());
        InvocationHandler handler = (proxy, method, arguments) -> {
            Method called = named.getMethod(method.getName());
            return called.invoke(arguments[0]);
        };
        return type.cast(Proxy.newProxyInstance(type.getClassLoader(), new Class<?>[] {type}, handler));
    }

    public static void main(String[] args) throws ReflectiveOperationException {
        Executables executables = calls(Executables.class);
        for (Method method : List.of(
                NamedCalls.class.getDeclaredMethod("main", String[].class), String.class.getMethod("format", String.class, Object[].class))) {
            System.out.println(executables.getParameterCount(method) + " " + executables.getParameters(method).length + " "
                    + executables.isVarArgs(method));
        }
        Modules modules = calls(Modules.class);
        System.out.println(modules.isNamed(Object.class.getModule()) + " " + modules.getName(Object.class.getModule()));
        Texts texts = calls(Texts.class);
        System.out.println(texts.isBlank(" ") + " " + texts.strip(" x "));
        System.out.println(calls(Years.class).isLeap(java.time.Year.of(2024)));
    }
}

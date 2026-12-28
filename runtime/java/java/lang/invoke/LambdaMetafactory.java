package java.lang.invoke;

import java.io.Serializable;
import java.util.Arrays;
import java.util.LinkedHashSet;
import java.util.Objects;
import java.util.Set;

/**
 * Makes objects of functional interfaces for programs that call this class themselves. The compiler
 * does the work of the lambda expressions in class files.
 */
public final class LambdaMetafactory {
    public static final int FLAG_SERIALIZABLE = 1 << 0;
    public static final int FLAG_MARKERS = 1 << 1;
    public static final int FLAG_BRIDGES = 1 << 2;

    private LambdaMetafactory() {}

    public static CallSite metafactory(
            MethodHandles.Lookup caller,
            String interfaceMethodName,
            MethodType factoryType,
            MethodType interfaceMethodType,
            MethodHandle implementation,
            MethodType dynamicMethodType)
            throws LambdaConversionException {
        ClassLoader loader = caller.lookupClass().getClassLoader();
        return site(loader, interfaceMethodName, factoryType, interfaceMethodType, implementation, dynamicMethodType, Set.of());
    }

    public static CallSite altMetafactory(
            MethodHandles.Lookup caller, String interfaceMethodName, MethodType factoryType, Object... args)
            throws LambdaConversionException {
        ClassLoader loader = caller.lookupClass().getClassLoader();
        int at = 0;
        var interfaceMethodType = argument(args, at++, MethodType.class);
        var implementation = argument(args, at++, MethodHandle.class);
        var dynamicMethodType = argument(args, at++, MethodType.class);
        int flags = argument(args, at++, Integer.class);
        var more = new LinkedHashSet<Class<?>>();
        if ((flags & FLAG_MARKERS) != 0) {
            int count = argument(args, at++, Integer.class);
            if (count < 0) {
                throw new IllegalArgumentException("negative argument count");
            }
            while (count-- > 0) {
                more.add(argument(args, at++, Class.class));
            }
        }
        if ((flags & FLAG_BRIDGES) != 0) {
            // A call through another type of the method has its arguments in objects too.
            int count = argument(args, at++, Integer.class);
            if (count < 0) {
                throw new IllegalArgumentException("negative argument count");
            }
            while (count-- > 0) {
                argument(args, at++, MethodType.class);
            }
        }
        if (at < args.length) {
            throw new IllegalArgumentException("too many arguments");
        }
        if ((flags & FLAG_SERIALIZABLE) != 0) {
            more.add(Serializable.class);
        }
        return site(loader, interfaceMethodName, factoryType, interfaceMethodType, implementation, dynamicMethodType, more);
    }

    private static <T> T argument(Object[] args, int index, Class<T> type) {
        if (index >= args.length) {
            throw new IllegalArgumentException("missing argument");
        }
        Object argument = args[index];
        Objects.requireNonNull(argument);
        if (!type.isInstance(argument)) {
            throw new IllegalArgumentException("argument has wrong type");
        }
        return type.cast(argument);
    }

    private static CallSite site(
            ClassLoader loader, String name, MethodType factoryType, MethodType interfaceMethodType,
            MethodHandle implementation, MethodType dynamicMethodType, Set<Class<?>> more)
            throws LambdaConversionException {
        Class<?> type = factoryType.returnType();
        check(type);
        var interfaces = new LinkedHashSet<Class<?>>();
        interfaces.add(type);
        for (Class<?> marker : more) {
            check(marker);
            interfaces.add(marker);
        }
        int captured = factoryType.parameterCount();
        int given = implementation.type().parameterCount();
        if (given != captured + interfaceMethodType.parameterCount()) {
            throw new LambdaConversionException(String.format(
                    "Incorrect number of parameters for method %s; %d captured parameters, %d functional interface method parameters, %d implementation parameters",
                    implementation, captured, interfaceMethodType.parameterCount(), given));
        }
        if (dynamicMethodType.parameterCount() != interfaceMethodType.parameterCount()) {
            throw new LambdaConversionException(String.format(
                    "Incorrect number of parameters for dynamic method type %s; expected %d",
                    dynamicMethodType, interfaceMethodType.parameterCount()));
        }
        // The arguments come as the interface has them, and the lambda knows more about their types.
        MethodHandle target;
        try {
            target = implementation
                    .asType(dynamicMethodType.insertParameterTypes(0, factoryType.parameterArray()))
                    .asType(interfaceMethodType.insertParameterTypes(0, factoryType.parameterArray()));
        } catch (WrongMethodTypeException e) {
            throw new LambdaConversionException(e.getMessage());
        }
        Class<?>[] all = interfaces.toArray(new Class<?>[0]);
        if (captured == 0) {
            // Every call gives the same object.
            return new ConstantCallSite(
                    MethodHandles.constant(type, InterfaceObjects.make(loader, type, all, name, target)));
        }
        return new ConstantCallSite(new MethodHandle(factoryType) {
            @Override
            Object call(Object[] args) {
                return InterfaceObjects.make(loader, type, all, name, target, Arrays.copyOf(args, args.length, Object[].class));
            }
        });
    }

    private static void check(Class<?> type) throws LambdaConversionException {
        if (!type.isInterface()) {
            throw new LambdaConversionException(type.getName() + " is not an interface");
        }
    }
}

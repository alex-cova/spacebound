package java.lang.invoke;

import java.lang.annotation.ElementType;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;
import java.lang.constant.MethodHandleDesc;
import java.util.Arrays;
import java.util.List;
import java.util.Objects;
import java.util.Optional;
import sun.invoke.util.Wrapper;

/**
 * Method handles without generated code. The compiler turns a call of
 * <code>invokeExact</code> or <code>invoke</code> into one of {@link #link}, which has the arguments
 * in an array. See the README of these sources.
 */
public abstract class MethodHandle {
    @Target(ElementType.METHOD)
    @Retention(RetentionPolicy.RUNTIME)
    @interface PolymorphicSignature {}

    private final MethodType type;
    private String descriptor;

    MethodHandle(MethodType type) {
        this.type = Objects.requireNonNull(type);
    }

    public MethodType type() {
        return type;
    }

    public Optional<MethodHandleDesc> describeConstable() {
        return Optional.empty();
    }

    public final native @PolymorphicSignature Object invokeExact(Object... args) throws Throwable;

    public final native @PolymorphicSignature Object invoke(Object... args) throws Throwable;

    /**
     * Calls the target. Primitive arguments have the wrappers of the parameter types, and so has a
     * primitive result. The array belongs to the callee.
     */
    abstract Object call(Object[] args) throws Throwable;

    /** A call site: its type, and whether it must be the type of the handle. */
    static Object link(MethodHandle handle, Object[] args, String descriptor, Class<?> caller, boolean exact)
            throws Throwable {
        String own = handle.descriptor;
        if (own == null) {
            handle.descriptor = own = handle.type.toMethodDescriptorString();
        }
        if (own.equals(descriptor)) {
            return handle.call(args);
        }
        MethodType wanted = MethodType.fromMethodDescriptorString(descriptor, caller.getClassLoader());
        if (exact) {
            throw new WrongMethodTypeException("handle's method type " + handle.type + " but found " + wanted);
        }
        return handle.asType(wanted).call(args);
    }

    public Object invokeWithArguments(Object... arguments) throws Throwable {
        MethodHandle target = this;
        int count = arguments.length;
        if (!isVarargsCollector() && count != type.parameterCount()) {
            throw new WrongMethodTypeException("cannot convert " + this + " to " + MethodType.genericMethodType(count));
        }
        return target.asType(MethodType.genericMethodType(count)).call(arguments.clone());
    }

    public Object invokeWithArguments(List<?> arguments) throws Throwable {
        return invokeWithArguments(arguments.toArray());
    }

    public MethodHandle asType(MethodType newType) {
        if (newType == type) {
            return this;
        }
        if (!type.isConvertibleTo(newType)) {
            throw new WrongMethodTypeException("cannot convert " + this + " to " + newType);
        }
        return new Converted(this, newType, false);
    }

    public MethodHandle asSpreader(Class<?> arrayType, int arrayLength) {
        return asSpreader(type.parameterCount() - arrayLength, arrayType, arrayLength);
    }

    public MethodHandle asSpreader(int pos, Class<?> arrayType, int arrayLength) {
        checkArray(arrayType, arrayLength);
        if (pos < 0 || pos + arrayLength > type.parameterCount()) {
            throw new IllegalArgumentException("bad spread array length");
        }
        MethodType others = type.dropParameterTypes(pos, pos + arrayLength);
        MethodHandle target = asType(others.insertParameterTypes(pos, nCopies(arrayType.getComponentType(), arrayLength)));
        MethodType needed = others.insertParameterTypes(pos, arrayType);
        return new Combined(needed) {
            @Override
            Object call(Object[] args) throws Throwable {
                Object array = args[pos];
                int length = array == null ? 0 : java.lang.reflect.Array.getLength(array);
                if (array == null && arrayLength != 0) {
                    throw new NullPointerException("null array reference");
                }
                if (length != arrayLength) {
                    throw new IllegalArgumentException("array is not of length " + arrayLength);
                }
                Object[] all = new Object[args.length - 1 + length];
                System.arraycopy(args, 0, all, 0, pos);
                for (int i = 0; i < length; i++) {
                    all[pos + i] = java.lang.reflect.Array.get(array, i);
                }
                System.arraycopy(args, pos + 1, all, pos + length, args.length - pos - 1);
                return target.call(all);
            }
        };
    }

    public MethodHandle asCollector(Class<?> arrayType, int arrayLength) {
        return asCollector(type.parameterCount() - 1, arrayType, arrayLength);
    }

    public MethodHandle asCollector(int pos, Class<?> arrayType, int arrayLength) {
        checkArray(arrayType, arrayLength);
        if (pos < 0 || pos >= type.parameterCount() || !type.parameterType(pos).isAssignableFrom(arrayType)) {
            throw new IllegalArgumentException("array type not assignable to argument: " + this + ", " + arrayType);
        }
        Class<?> element = arrayType.getComponentType();
        MethodType collected = type.dropParameterTypes(pos, pos + 1)
                .insertParameterTypes(pos, nCopies(element, arrayLength));
        MethodHandle target = this;
        return new Combined(collected) {
            @Override
            Object call(Object[] args) throws Throwable {
                Object array = java.lang.reflect.Array.newInstance(element, arrayLength);
                for (int i = 0; i < arrayLength; i++) {
                    java.lang.reflect.Array.set(array, i, args[pos + i]);
                }
                Object[] all = new Object[args.length - arrayLength + 1];
                System.arraycopy(args, 0, all, 0, pos);
                all[pos] = array;
                System.arraycopy(args, pos + arrayLength, all, pos + 1, args.length - pos - arrayLength);
                return target.call(all);
            }
        };
    }

    public MethodHandle asVarargsCollector(Class<?> arrayType) {
        Objects.requireNonNull(arrayType);
        int last = type.parameterCount() - 1;
        if (!arrayType.isArray() || last < 0 || !type.parameterType(last).isAssignableFrom(arrayType)) {
            throw new IllegalArgumentException("array type not assignable to trailing argument: " + this + ", " + arrayType);
        }
        return new Collector(asFixedArity(), arrayType);
    }

    public MethodHandle withVarargs(boolean makeVarargs) {
        if (makeVarargs == isVarargsCollector()) {
            return this;
        }
        return makeVarargs ? asVarargsCollector(type.lastParameterType()) : asFixedArity();
    }

    public boolean isVarargsCollector() {
        return false;
    }

    public MethodHandle asFixedArity() {
        return this;
    }

    public MethodHandle bindTo(Object x) {
        if (type.parameterCount() == 0 || type.parameterType(0).isPrimitive()) {
            throw new IllegalArgumentException("no leading reference parameter");
        }
        return MethodHandles.insertArguments(asFixedArity(), 0, x);
    }

    @Override
    public String toString() {
        return "MethodHandle" + type;
    }

    static Class<?>[] nCopies(Class<?> type, int count) {
        Class<?>[] all = new Class<?>[count];
        Arrays.fill(all, type);
        return all;
    }

    private static void checkArray(Class<?> arrayType, int length) {
        if (!arrayType.isArray()) {
            throw new IllegalArgumentException("not an array type: " + arrayType.getName());
        }
        if (length < 0 || length > 255) {
            throw new IllegalArgumentException("array length is not legal: " + length);
        }
    }

    /** A handle whose code is in a method of a nested class. */
    abstract static class Combined extends MethodHandle {
        Combined(MethodType type) {
            super(type);
        }
    }

    /** Collects the last arguments, unless a call gives an array. */
    private static final class Collector extends MethodHandle {
        private final MethodHandle target;
        private final Class<?> arrayType;

        Collector(MethodHandle target, Class<?> arrayType) {
            super(target.type());
            this.target = target;
            this.arrayType = arrayType;
        }

        @Override
        Object call(Object[] args) throws Throwable {
            return target.call(args);
        }

        @Override
        public boolean isVarargsCollector() {
            return true;
        }

        @Override
        public MethodHandle asFixedArity() {
            return target;
        }

        @Override
        public MethodHandle asType(MethodType newType) {
            if (newType == type()) {
                return this;
            }
            int fixed = type().parameterCount() - 1;
            int given = newType.parameterCount();
            if (given == fixed + 1 && type().lastParameterType().isAssignableFrom(newType.lastParameterType())) {
                return target.asType(newType);
            }
            if (given < fixed) {
                throw new WrongMethodTypeException("cannot build collector: " + this + " to " + newType);
            }
            return target.asCollector(arrayType, given - fixed).asType(newType);
        }
    }

    /** Changes the types of arguments and result. */
    static final class Converted extends MethodHandle {
        private final MethodHandle target;
        private final boolean explicit;

        Converted(MethodHandle target, MethodType type, boolean explicit) {
            super(type);
            this.target = target;
            this.explicit = explicit;
        }

        @Override
        Object call(Object[] args) throws Throwable {
            MethodType from = type();
            MethodType to = target.type();
            for (int i = 0; i < args.length; i++) {
                args[i] = convert(args[i], from.parameterType(i), to.parameterType(i));
            }
            return convert(target.call(args), to.returnType(), from.returnType());
        }

        private Object convert(Object value, Class<?> from, Class<?> to) {
            if (from == to || to == void.class) {
                return value;
            }
            if (from == void.class) {
                return to.isPrimitive() ? Wrapper.forPrimitiveType(to).zero() : null;
            }
            if (!to.isPrimitive()) {
                // The JVM does not check that an object has an interface.
                return to.isInterface() && !from.isPrimitive() ? value : to.cast(value);
            }
            Wrapper wanted = Wrapper.forPrimitiveType(to);
            if (value == null) {
                if (explicit) {
                    return wanted.zero();
                }
                throw new NullPointerException("Cannot unbox a null value");
            }
            if (!explicit && !(from.isPrimitive() && from != to) && !Wrapper.isWrapperType(value.getClass())) {
                throw new ClassCastException("Cannot cast " + value.getClass().getName() + " to " + wanted.wrapperType().getName());
            }
            return explicit ? number(value, wanted) : widened(value, wanted);
        }
    }

    /** A wrapped value as one of a type with a greater range, as an assignment does. */
    static Object widened(Object value, Wrapper wanted) {
        Wrapper has = Wrapper.isWrapperType(value.getClass()) ? Wrapper.forWrapperType(value.getClass()) : null;
        if (has == wanted) {
            return value;
        }
        if (has == null || !wanted.isConvertibleFrom(has)) {
            throw new ClassCastException("Cannot cast " + value.getClass().getName() + " to " + wanted.wrapperType().getName());
        }
        return number(value, wanted);
    }

    /** A wrapped value as a cast between primitive types makes it. */
    static Object number(Object value, Wrapper wanted) {
        Number number;
        if (value instanceof Boolean flag) {
            number = flag ? 1 : 0;
        } else if (value instanceof Character letter) {
            number = (int) letter;
        } else {
            number = (Number) value;
        }
        return switch (wanted) {
            case BOOLEAN -> (number.byteValue() & 1) != 0;
            case BYTE -> number.byteValue();
            case SHORT -> number instanceof Float || number instanceof Double ? (Object) (short) number.intValue() : number.shortValue();
            case CHAR -> (char) number.intValue();
            case INT -> number.intValue();
            case LONG -> number.longValue();
            case FLOAT -> number.floatValue();
            case DOUBLE -> number.doubleValue();
            default -> throw new InternalError(wanted.toString());
        };
    }
}

package java.lang;

import java.lang.invoke.MethodType;
import java.util.ArrayList;
import java.util.EnumSet;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.stream.Stream;

/**
 * The JDK's class walks the frames of the JVM. Here a walk goes over the trace
 * of an exception made for it. It has no frames of reflection to show or hide,
 * and does not know the types of a method. See the README of these sources.
 */
public final class StackWalker {
    public interface StackFrame {
        String getClassName();

        String getMethodName();

        Class<?> getDeclaringClass();

        default MethodType getMethodType() {
            throw new UnsupportedOperationException();
        }

        default String getDescriptor() {
            throw new UnsupportedOperationException();
        }

        int getByteCodeIndex();

        String getFileName();

        int getLineNumber();

        boolean isNativeMethod();

        StackTraceElement toStackTraceElement();
    }

    public enum Option {
        RETAIN_CLASS_REFERENCE,
        SHOW_REFLECT_FRAMES,
        SHOW_HIDDEN_FRAMES
    }

    private record Frame(StackTraceElement element, boolean retainsClass) implements StackFrame {
        @Override
        public String getClassName() {
            return element.getClassName();
        }

        @Override
        public String getMethodName() {
            return element.getMethodName();
        }

        @Override
        public Class<?> getDeclaringClass() {
            if (!retainsClass) {
                throw new UnsupportedOperationException("No access to RETAIN_CLASS_REFERENCE");
            }
            return classOf(element);
        }

        @Override
        public MethodType getMethodType() {
            throw new UnsupportedOperationException("Spacebound's stack frames have no method types");
        }

        @Override
        public String getDescriptor() {
            throw new UnsupportedOperationException("Spacebound's stack frames have no method types");
        }

        @Override
        public int getByteCodeIndex() {
            throw new UnsupportedOperationException("Spacebound's stack frames have no bytecode");
        }

        @Override
        public String getFileName() {
            return element.getFileName();
        }

        @Override
        public int getLineNumber() {
            return element.getLineNumber();
        }

        @Override
        public boolean isNativeMethod() {
            return element.isNativeMethod();
        }

        @Override
        public StackTraceElement toStackTraceElement() {
            return element;
        }

        @Override
        public String toString() {
            return element.toString();
        }
    }

    private final boolean retainsClass;

    private StackWalker(Set<Option> options) {
        retainsClass = options.contains(Option.RETAIN_CLASS_REFERENCE);
    }

    public static StackWalker getInstance() {
        return new StackWalker(EnumSet.noneOf(Option.class));
    }

    public static StackWalker getInstance(Option option) {
        return new StackWalker(EnumSet.of(Objects.requireNonNull(option)));
    }

    public static StackWalker getInstance(Set<Option> options) {
        return new StackWalker(options.isEmpty() ? EnumSet.noneOf(Option.class) : EnumSet.copyOf(options));
    }

    public static StackWalker getInstance(Set<Option> options, int estimateDepth) {
        if (estimateDepth <= 0) {
            throw new IllegalArgumentException("estimateDepth must be > 0");
        }
        return getInstance(options);
    }

    public <T> T walk(Function<? super Stream<StackFrame>, ? extends T> function) {
        Objects.requireNonNull(function);
        return function.apply(frames().stream());
    }

    public void forEach(Consumer<? super StackFrame> action) {
        Objects.requireNonNull(action);
        frames().forEach(action);
    }

    public Class<?> getCallerClass() {
        if (!retainsClass) {
            throw new UnsupportedOperationException(
                    "This stack walker does not have RETAIN_CLASS_REFERENCE access");
        }
        List<StackFrame> frames = frames();
        if (frames.size() < 2) {
            throw new IllegalCallerException("no caller frame");
        }
        return frames.get(1).getDeclaringClass();
    }

    /** The frames below the method of this class that was called. */
    private List<StackFrame> frames() {
        List<StackFrame> frames = new ArrayList<>();
        for (StackTraceElement element : new Throwable().getStackTrace()) {
            if (!frames.isEmpty() || !element.getClassName().equals(StackWalker.class.getName())) {
                frames.add(new Frame(element, retainsClass));
            }
        }
        return frames;
    }

    private static Class<?> classOf(StackTraceElement element) {
        try {
            return Class.forName(element.getClassName(), false, ClassLoader.getSystemClassLoader());
        } catch (ClassNotFoundException e) {
            throw new InternalError(e);
        }
    }
}

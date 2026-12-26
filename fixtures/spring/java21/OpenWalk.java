import java.util.List;
import java.util.Set;
import java.util.function.Supplier;
import java.util.stream.Collectors;

/** Who called a method, as programs and loggers ask. */
public class OpenWalk {
    static class Caller {
        static Class<?> ask() {
            return StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE).getCallerClass();
        }

        static String askTwice() {
            return ask().getName();
        }
    }

    static List<String> names(StackWalker walker) {
        return walker.walk(frames -> frames.map(StackWalker.StackFrame::getMethodName).collect(Collectors.toList()));
    }

    static List<String> deeper(int depth, StackWalker walker) {
        return depth == 0 ? names(walker) : deeper(depth - 1, walker);
    }

    public static void main(String[] args) {
        StackWalker plain = StackWalker.getInstance();
        System.out.println(names(plain) + " " + deeper(2, plain));
        System.out.println(Caller.ask() + " " + Caller.askTwice());
        Supplier<Object> found = () -> plain.walk(frames -> frames.skip(1).findFirst()).get();
        System.out.println(found.get());
        plain.forEach(System.out::println);
        StackWalker.StackFrame frame = StackWalker.getInstance(Set.of(StackWalker.Option.RETAIN_CLASS_REFERENCE))
                .walk(frames -> frames.findFirst()).orElseThrow();
        System.out.println(frame.getDeclaringClass() + " " + frame.getClassName() + " " + frame.getFileName() + " "
                + frame.getLineNumber() + " " + frame.isNativeMethod() + " " + frame.toStackTraceElement());
        try {
            plain.getCallerClass();
        } catch (UnsupportedOperationException e) {
            System.out.println(e.getMessage());
        }
        try {
            plain.walk(frames -> frames.findFirst().get().getDeclaringClass());
        } catch (UnsupportedOperationException e) {
            System.out.println(e.getMessage());
        }
        try {
            StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE).getCallerClass();
        } catch (IllegalCallerException e) {
            System.out.println(e.getMessage());
        }
    }
}

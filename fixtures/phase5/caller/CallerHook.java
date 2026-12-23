import jdk.internal.reflect.Reflection;

/// Spacebound exercises `getCallerClass` directly. The JVM throws
/// `InternalError` without a real caller-sensitive frame; compare Spacebound only.
public class CallerHook {
    static String probe() {
        return Reflection.getCallerClass().getSimpleName();
    }

    public static void main(String[] args) {
        System.out.println(probe());
    }
}
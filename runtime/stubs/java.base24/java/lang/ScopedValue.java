package java.lang;

/** JDK 25's interface, for the compiler only. See scripts/build-runtime-classes.sh. */
public final class ScopedValue<T> {
    @FunctionalInterface
    public interface CallableOp<T, X extends Throwable> {
        T call() throws X;
    }
}

package java.security;

/** Privileged actions, which only run, as there is no security manager. See the README of these sources. */
final class AccessControllerMethods {
    static <T> T doPrivileged(PrivilegedAction<T> action) {
        return action.run();
    }

    static <T> T doPrivileged(PrivilegedAction<T> action, AccessControlContext context) {
        return action.run();
    }

    static <T> T doPrivileged(PrivilegedAction<T> action, AccessControlContext context, Permission... permissions) {
        return action.run();
    }

    static <T> T doPrivileged(PrivilegedExceptionAction<T> action) throws PrivilegedActionException {
        try {
            return action.run();
        } catch (RuntimeException e) {
            throw e;
        } catch (Exception e) {
            throw new PrivilegedActionException(e);
        }
    }

    static <T> T doPrivileged(PrivilegedExceptionAction<T> action, AccessControlContext context)
            throws PrivilegedActionException {
        return doPrivileged(action);
    }

    static <T> T doPrivileged(
            PrivilegedExceptionAction<T> action, AccessControlContext context, Permission... permissions)
            throws PrivilegedActionException {
        return doPrivileged(action);
    }

    static <T> T doPrivilegedWithCombiner(PrivilegedAction<T> action) {
        return action.run();
    }

    static <T> T doPrivilegedWithCombiner(PrivilegedAction<T> action, AccessControlContext context, Permission... permissions) {
        return action.run();
    }

    static <T> T doPrivilegedWithCombiner(PrivilegedExceptionAction<T> action) throws PrivilegedActionException {
        return doPrivileged(action);
    }

    static <T> T doPrivilegedWithCombiner(
            PrivilegedExceptionAction<T> action, AccessControlContext context, Permission... permissions)
            throws PrivilegedActionException {
        return doPrivileged(action);
    }

    static ProtectionDomain getProtectionDomain(Class<?> type) {
        return type.getProtectionDomain();
    }
}

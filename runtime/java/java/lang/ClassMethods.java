package java.lang;

import java.util.Objects;

/** Methods of <code>Class</code> that the runtime does not have. See the README of these sources. */
final class ClassMethods {
    static Class<?> forName(Module module, String name) {
        Objects.requireNonNull(module);
        Objects.requireNonNull(name);
        try {
            Class<?> found = Class.forName(name, false, module.getClassLoader());
            return found.getModule() == module ? found : null;
        } catch (ClassNotFoundException e) {
            return null;
        }
    }

    static boolean isHidden(Class<?> type) {
        return false;
    }

    /** Classes in a native program have no signatures. */
    static Object[] getSigners(Class<?> type) {
        return null;
    }
}

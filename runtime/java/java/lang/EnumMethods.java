package java.lang;

import java.util.Optional;

/** Methods of <code>Enum</code> that the runtime does not have. See the README of these sources. */
final class EnumMethods {
    static <E extends Enum<E>> Optional<Enum.EnumDesc<E>> describeConstable(Enum<E> constant) {
        return constant.getDeclaringClass().describeConstable().map(type -> Enum.EnumDesc.of(type, constant.name()));
    }

    static int hashCode(Enum<?> constant) {
        return System.identityHashCode(constant);
    }
}

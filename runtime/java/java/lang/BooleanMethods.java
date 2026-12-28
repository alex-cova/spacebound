package java.lang;

import java.lang.constant.ConstantDescs;
import java.lang.constant.DynamicConstantDesc;
import java.util.Optional;

/** Methods of <code>Boolean</code> that the runtime does not have. See the README of these sources. */
final class BooleanMethods {
    static int compareTo(Boolean value, Boolean other) {
        return Boolean.compare(value.booleanValue(), other.booleanValue());
    }

    static Optional<DynamicConstantDesc<Boolean>> describeConstable(Boolean value) {
        return Optional.of(value ? ConstantDescs.TRUE : ConstantDescs.FALSE);
    }
}

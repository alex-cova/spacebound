package java.util;

import java.util.stream.Stream;

/** Methods of <code>Optional</code> that the runtime does not have. See the README of these sources. */
final class OptionalMethods {
    static <T> Stream<T> stream(Optional<T> optional) {
        return optional.isPresent() ? Stream.of(optional.get()) : Stream.empty();
    }
}

package java.lang.module;

import java.net.URI;
import java.util.Optional;

/** Methods of <code>ModuleReference</code> that the runtime does not have. See the README of these sources. */
final class ModuleReferenceMethods {
    /** There are only the modules of the JDK. */
    static Optional<URI> location(ModuleReference reference) {
        return Optional.of(URI.create("jrt:/" + reference.descriptor().name()));
    }
}

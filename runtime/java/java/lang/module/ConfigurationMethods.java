package java.lang.module;

import java.util.Objects;
import java.util.Optional;

/** Methods of <code>Configuration</code> that the runtime does not have. See the README of these sources. */
final class ConfigurationMethods {
    static Optional<ResolvedModule> findModule(Configuration configuration, String name) {
        Objects.requireNonNull(name);
        for (ResolvedModule module : configuration.modules()) {
            if (module.name().equals(name)) {
                return Optional.of(module);
            }
        }
        return Optional.empty();
    }
}

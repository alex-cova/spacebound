package java.lang;

import java.lang.module.ResolvedModule;
import java.util.HashSet;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;

/** Methods of the only <code>ModuleLayer</code>, with the modules of the JDK. See the README of these sources. */
final class ModuleLayerMethods {
    /** The module with this name, or null if the layer has none. */
    private static native Module module(String name);

    static Optional<Module> findModule(ModuleLayer layer, String name) {
        return Optional.ofNullable(module(Objects.requireNonNull(name)));
    }

    static Set<Module> modules(ModuleLayer layer) {
        Set<Module> modules = new HashSet<>();
        for (ResolvedModule each : layer.configuration().modules()) {
            modules.add(module(each.name()));
        }
        return Set.copyOf(modules);
    }

    static ClassLoader findLoader(ModuleLayer layer, String name) {
        return findModule(layer, name)
                .orElseThrow(() -> new IllegalArgumentException("Module " + name + " not known to this layer"))
                .getClassLoader();
    }
}

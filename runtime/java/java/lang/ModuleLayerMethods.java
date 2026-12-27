package java.lang;

import java.lang.module.Configuration;
import java.lang.module.ResolvedModule;
import java.util.HashSet;
import java.util.List;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import java.util.function.Function;

/** Methods of the only <code>ModuleLayer</code>, with the modules of the JDK. See the README of these sources. */
final class ModuleLayerMethods {
    /** The module with this name, or null if the layer has none. */
    private static native Module module(String name);

    /** The sentinel empty layer, which has no modules and no parents. */
    private static native ModuleLayer emptyLayer();

    /** Whether this is the boot layer rather than the empty layer. */
    private static native boolean isBoot(ModuleLayer layer);

    static Optional<Module> findModule(ModuleLayer layer, String name) {
        if (!isBoot(layer)) {
            return Optional.empty();
        }
        return Optional.ofNullable(module(Objects.requireNonNull(name)));
    }

    static Set<Module> modules(ModuleLayer layer) {
        if (!isBoot(layer)) {
            return Set.of();
        }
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

    static List<ModuleLayer> parents(ModuleLayer layer) {
        return isBoot(layer) ? List.of(emptyLayer()) : List.of();
    }

    static String toString(ModuleLayer layer) {
        if (!isBoot(layer)) {
            return "";
        }
        StringBuilder text = new StringBuilder();
        for (Module module : modules(layer)) {
            if (text.length() > 0) {
                text.append(", ");
            }
            text.append(module.getName());
        }
        return text.toString();
    }

    private static UnsupportedOperationException unsupportedLayer() {
        return new UnsupportedOperationException(
                "Spacebound has only the boot ModuleLayer; it cannot define another layer");
    }

    static ModuleLayer empty() {
        return emptyLayer();
    }

    static ModuleLayer defineModulesWithOneLoader(
            ModuleLayer layer, Configuration configuration, ClassLoader parentLoader) {
        throw unsupportedLayer();
    }

    static ModuleLayer defineModulesWithManyLoaders(
            ModuleLayer layer, Configuration configuration, ClassLoader parentLoader) {
        throw unsupportedLayer();
    }

    static ModuleLayer defineModules(
            ModuleLayer layer, Configuration configuration, Function<String, ClassLoader> loaderFor) {
        throw unsupportedLayer();
    }

    static ModuleLayer.Controller defineModulesWithOneLoader(
            ModuleLayer layer, Configuration configuration, List<ModuleLayer> parentLayers,
            ClassLoader parentLoader) {
        throw unsupportedLayer();
    }

    static ModuleLayer.Controller defineModulesWithManyLoaders(
            ModuleLayer layer, Configuration configuration, List<ModuleLayer> parentLayers,
            ClassLoader parentLoader) {
        throw unsupportedLayer();
    }

    static ModuleLayer.Controller defineModules(
            ModuleLayer layer, Configuration configuration, List<ModuleLayer> parentLayers,
            Function<String, ClassLoader> loaderFor) {
        throw unsupportedLayer();
    }
}

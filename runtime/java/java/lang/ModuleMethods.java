package java.lang;

import java.io.IOException;
import java.io.InputStream;
import java.util.Objects;

/** Methods of <code>Module</code> that the runtime does not have. See the README of these sources. */
final class ModuleMethods {
    /** The build finds the providers of a service that a class names, wherever it is. */
    static boolean canUse(Module module, Class<?> service) {
        Objects.requireNonNull(service);
        return true;
    }

    static Module addUses(Module module, Class<?> service) {
        Objects.requireNonNull(service);
        return module;
    }

    static ModuleLayer getLayer(Module module) {
        return module.isNamed() ? ModuleLayer.boot() : null;
    }

    static InputStream getResourceAsStream(Module module, String name) throws IOException {
        String path = name.startsWith("/") ? name.substring(1) : name;
        ClassLoader loader = module.getClassLoader();
        return loader == null ? Object.class.getResourceAsStream("/" + path) : loader.getResourceAsStream(path);
    }
}

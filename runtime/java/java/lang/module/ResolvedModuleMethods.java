package java.lang.module;

/** Methods of <code>ResolvedModule</code> that the runtime does not have. See the README of these sources. */
final class ResolvedModuleMethods {
    static ModuleReference reference(ResolvedModule module) {
        for (ModuleReference reference : ModuleFinder.ofSystem().findAll()) {
            if (reference.descriptor().name().equals(module.name())) {
                return reference;
            }
        }
        throw new InternalError(module.name());
    }

    static Configuration configuration(ResolvedModule module) {
        return ModuleLayer.boot().configuration();
    }
}

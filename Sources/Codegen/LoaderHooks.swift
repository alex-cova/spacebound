import Analysis
import ClassFile

/// Class loaders run the JDK's own `ClassLoader`, compiled when a program
/// names it. Every class is in the image, so its native methods look there,
/// and defining a class from bytes throws. The application and platform
/// loaders are objects of the runtime with the methods of `ClassLoader`; see
/// `emitLoaderAdoption`. Modules are objects of the runtime.
let classLoader = "java/lang/ClassLoader"
private let urlClassLoader = "java/net/URLClassLoader"
private let moduleOwner = "java/lang/Module"
private let bootLoader = "jdk/internal/loader/BootLoader"
private let moduleClass = "Ljava/lang/Module;"

func loaderFunction(owner: String, name: String, descriptor: String) -> String? {
    switch (owner, name) {
    case (classLoader, "findLoadedClass0"): return "spacebound_loader_find_loaded"
    case (classLoader, "findBootstrapClass"): return "spacebound_loader_find_bootstrap"
    case (classLoader, "getSystemClassLoader"), (classLoader, "getBuiltinAppClassLoader"):
        return "spacebound_loader_app"
    case (classLoader, "getPlatformClassLoader"), (classLoader, "getBuiltinPlatformClassLoader"):
        return "spacebound_loader_platform"
    case ("jdk/internal/loader/ClassLoaders", "platformClassLoader"): return "spacebound_loader_platform"
    case (bootLoader, "findResource") where descriptor == "(Ljava/lang/String;)Ljava/net/URL;":
        return "spacebound_loader_resource_url"
    case ("java/lang/Thread", "setContextClassLoader"): return "spacebound_thread_set_context_class_loader"
    case ("java/lang/Class", "getModule"): return "spacebound_class_get_module"
    case ("java/lang/Class", "getResource"), ("java/lang/Class", "getResourceAsStream"):
        return "spacebound_class_resource_url"
    case ("java/lang/Class", "forName") where descriptor.hasSuffix("ZLjava/lang/ClassLoader;)Ljava/lang/Class;"):
        return "spacebound_class_for_name_with"
    case (perfCounter, "increment"): return "spacebound_perf_counter_increment"
    case (perfCounter, "addTime"), (perfCounter, "addElapsedTimeFrom"): return "spacebound_perf_counter_add"
    case ("java/lang/module/ModuleFinder", "ofSystem"): return "spacebound_module_finder"
    case ("java/lang/ModuleLayer", "boot"): return "spacebound_module_layer"
    case ("java/lang/ModuleLayer", "configuration"): return "spacebound_module_configuration"
    case ("java/lang/module/ModuleReference", "descriptor"): return "spacebound_module_descriptor"
    case ("java/lang/module/ModuleDescriptor", "name"), ("java/lang/module/ResolvedModule", "name"):
        return "spacebound_module_part_name"
    case ("java/lang/Class", "getDeclaringClass"): return "spacebound_class_declaring_class"
    case ("java/lang/Class", "getDeclaredClasses"): return "spacebound_class_member_classes"
    case ("java/lang/Class", "getEnclosingClass"): return "spacebound_class_enclosing_class"
    case ("java/lang/Class", "getEnclosingMethod"): return "spacebound_class_enclosing_method"
    case ("java/lang/Class", "getEnclosingConstructor"): return "spacebound_class_enclosing_constructor"
    case ("java/lang/Class", "isMemberClass"): return "spacebound_class_is_member"
    case ("java/lang/Class", "isLocalClass"): return "spacebound_class_is_local"
    case ("java/lang/Class", "isAnonymousClass"): return "spacebound_class_is_anonymous"
    default: return owner == moduleOwner ? moduleFunction(name: name, descriptor: descriptor) : nil
    }
}

private func moduleFunction(name: String, descriptor: String) -> String? {
    switch (name, descriptor) {
    case ("<init>", "(Ljava/lang/ClassLoader;)V"): return "spacebound_module_init"
    case ("getName", _): return "spacebound_module_get_name"
    case ("isNamed", _): return "spacebound_module_is_named"
    case ("getClassLoader", _): return "spacebound_module_get_loader"
    case ("toString", _): return "spacebound_module_to_string"
    case ("isExported", "(Ljava/lang/String;)Z"): return "spacebound_module_exports"
    case ("isExported", "(Ljava/lang/String;\(moduleClass))Z"): return "spacebound_module_exports_to"
    case ("isOpen", "(Ljava/lang/String;)Z"): return "spacebound_module_opens"
    case ("isOpen", "(Ljava/lang/String;\(moduleClass))Z"): return "spacebound_module_opens_to"
    case ("canRead", _): return "spacebound_module_can_read"
    case ("getDescriptor", "()Ljava/lang/module/ModuleDescriptor;"):
        return "spacebound_module_get_descriptor"
    case ("addReads0", "(Ljava/lang/Module;Ljava/lang/Module;)V"):
        return "spacebound_module_add_reads0"
    case ("addExports0", "(Ljava/lang/Module;Ljava/lang/String;Ljava/lang/Module;)V"):
        return "spacebound_module_add_exports0"
    case ("addExportsToAll0", "(Ljava/lang/Module;Ljava/lang/String;)V"):
        return "spacebound_module_add_exports_to_all0"
    case ("addExportsToAllUnnamed0", "(Ljava/lang/Module;Ljava/lang/String;)V"):
        return "spacebound_module_add_exports_to_all_unnamed0"
    case ("defineModule0", "(Ljava/lang/Module;ZLjava/lang/String;Ljava/lang/String;[Ljava/lang/Object;)V"):
        return "spacebound_module_define_module0"
    default: return nil
    }
}

func loaderAnswer(owner: String, name: String) -> Int? {
    switch (owner, name) {
    // A loader without a lock for each name locks itself.
    case (classLoader, "registerAsParallelCapable"): return 1
    case ("java/lang/ClassLoader$ParallelLoaders", "isRegistered"): return 0
    case (bootLoader, "hasClassPath"): return 0
    // Nothing looks up native code through a loader.
    case ("jdk/internal/loader/NativeLibraries", "newInstance"): return 0
    // Timers of class loading. Their methods are hooks; see `ignoresReceiver`.
    case (perfCounter, _) where name.hasPrefix("get"): return 0
    default: return nil
    }
}

let perfCounter = "jdk/internal/perf/PerfCounter"

/// Objects that are null here: the domain of the classes that a loader
/// defines, and where they came from. No loader defines any. The address of
/// `JceSecurity` stands for a class without a place, in a method that
/// `JceSecurityMethods` replaces.
func isIgnoredObject(caller: String, name: String) -> Bool {
    caller == classLoader && domainClasses.contains(name)
        || caller == "javax/crypto/JceSecurity" && name == "java/net/URL"
        || isIgnoredPermission(caller: caller, name: name)
}

private let domainClasses = ["java/security/ProtectionDomain", "java/security/CodeSource"]

/// Only the names of these classes are of use here. Nothing makes an object
/// of them, and what would make one aborts. The JDK's modules answer for their
/// names; see `loaderFunction`.
func isNameOnlyClass(_ name: String) -> Bool {
    name.hasPrefix("java/lang/module/") && addedMethodOwner(name) == nil
        || name == "java/lang/ModuleLayer"
}

/// Parts of class loading that need class files, packages or a security
/// manager.
func isUnimplementedLoaderCall(caller: String, owner: String, name: String) -> Bool {
    switch owner {
    case classLoader:
        return false
    default: return isUnimplementedLoaderClass(caller: caller, name: owner)
    }
}

func isUnimplementedLoaderClass(caller: String, name: String) -> Bool {
    if name == moduleOwner { return false }
    switch caller {
    case classLoader: return ["java/lang/SecurityManager", "java/lang/RuntimePermission"].contains(name)
    // It asks a security manager, and there is none.
    case _ where caller.hasPrefix(urlClassLoader):
        return ["java/lang/SecurityManager", "java/lang/RuntimePermission"].contains(name)
    default: return false
    }
}

/// The JDK's own `ServiceLoader` reads the files of the inputs that name the
/// providers of a service. Its other half looks in modules, and the program
/// is in none.
func isModuleProviderCall(caller: String, owner: String, name: String) -> Bool {
    owner == moduleProviderIterator && name == "iteratorFor"
        || owner == moduleOwner && name == "getDescriptor"
            && [serviceLoader, moduleProviderIterator].contains(caller)
}

func isUnimplementedServiceClass(caller: String, name: String) -> Bool {
    guard caller.hasPrefix(serviceLoader) else { return false }
    // Without a security manager, the code calls its actions directly. The
    // platform loader has no class path.
    return [bootLoader].contains(name)
        || name == "java/security/AccessController" && caller != serviceLoader
}

extension ModuleGen {
    /// `ClassLoader` gives its methods to the loaders of the runtime when it
    /// is part of the image.
    mutating func emitLoaderAdoption(meta: String) {
        guard classFile.thisClass == classLoader,
            let layout = try? instanceLayout(
            of: classLoader, hierarchy: context.hierarchy,
            context: MethodContext(className: classLoader, methodName: "<clinit>", descriptor: "()V"))
        else { return }
        let offsets = ["parent:Ljava/lang/ClassLoader;", "name:Ljava/lang/String;", "unnamedModule:\(moduleClass)"]
            .map { "i64 \(layout.fields[$0]?.byteOffset ?? 0)" }
        let load = vtableIndex(
            of: "loadClass", descriptor: "(Ljava/lang/String;)Ljava/lang/Class;", in: context) ?? -1
        emit(
            "  call void @spacebound_adopt_loaders(ptr @\(meta), i64 \(layout.size), \(offsets.joined(separator: ", ")), i32 \(load))"
        )
    }

    /// Functions of the runtime read the language and the country of a locale,
    /// and which one is the default.
    mutating func emitLocaleAdoption(meta: String, fieldGlobals: [String: String]) {
        let base = "sun/util/locale/BaseLocale"
        guard classFile.thisClass == localeOwner else { return }
        func offset(of field: String, in owner: String) -> Int {
            let layout = try? instanceLayout(
                of: owner, hierarchy: context.hierarchy,
                context: MethodContext(className: owner, methodName: "<clinit>", descriptor: "()V"))
            return layout?.fields[field]?.byteOffset ?? 0
        }
        let defaultLocale = mangleField(className: localeOwner, name: "defaultLocale", descriptor: "L\(localeOwner);")
        let offsets = ["language", "region", "variant", "script"].map { offset(of: "\($0):Ljava/lang/String;", in: base) }
        let localeExtensions = "sun/util/locale/LocaleExtensions"
        let extensions = [
            offset(of: "localeExtensions:L\(localeExtensions);", in: localeOwner),
            offset(of: "id:Ljava/lang/String;", in: localeExtensions),
        ]
        emit(
            "  call void @spacebound_adopt_locale(ptr @\(meta), i64 \(offset(of: "baseLocale:L\(base);", in: localeOwner)), "
                + (offsets + extensions).map { "i64 \($0)" }.joined(separator: ", ")
                + ", ptr \(fieldGlobals[defaultLocale] == nil ? "null" : "@\(defaultLocale)"))")
    }
}

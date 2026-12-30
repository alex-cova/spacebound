import ClassFile
import Foundation
import BuildSupport

/// Spring makes subclasses of a program's classes at run time: of each
/// `@Configuration` class, so that a `@Bean` method that calls another one gets
/// the bean, of each class with `@Lookup` methods, and of the classes of beans
/// for aspects, scoped proxies and `@Lazy`. A native image cannot load new
/// classes. This runs the same code of Spring on the JVM during the build, and
/// returns a directory with the classes it made, or nil if there are none.
/// Which beans an aspect applies to is known only when the program runs, so
/// every bean's class gets a subclass if the program uses aspects at all. The JVM initializes those classes, but
/// calls none of their methods and not the program's `main`.
///
/// Spring numbers the subclasses of a class in the order it needs them, which
/// can differ in the program. So the directory also has a version of Spring's
/// `SpringNamingPolicy` that knows them by what they were made for. It takes
/// the place of the one in the inputs.
public func runSpringClassMaker(inputs: [String], jdkHome: String?, verbose: Bool) throws -> URL? {
    guard let home = resolveJDKHome(explicit: jdkHome) else {
        throw BuildError.io("--spring-classes needs --jdk or JAVA_HOME (or java on PATH)")
    }
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("spacebound-spring-classes-\(UUID().uuidString)")
    let classes = directory.appendingPathComponent("classes")
    var keep = false
    defer { if !keep { try? FileManager.default.removeItem(at: directory) } }
    do {
        try FileManager.default.createDirectory(at: classes, withIntermediateDirectories: true)
        try springClassMaker.write(
            to: directory.appendingPathComponent("SpringClassMaker.java"), atomically: true, encoding: .utf8)
    } catch {
        throw BuildError.io("cannot create the directory for Spring's classes: \(error)")
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: home).appendingPathComponent("bin/java")
    process.arguments = [
        "-cp", inputs.joined(separator: ":"),
        directory.appendingPathComponent("SpringClassMaker.java").path, classes.path,
    ] + inputs
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
        try process.run()
    } catch {
        throw BuildError.io("--spring-classes cannot run \(home)/bin/java: \(error)")
    }
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw BuildError.io("--spring-classes: Spring failed on the JVM:\n\(output)")
    }
    let made = try ClassSource.load(path: classes.path).count
    if verbose { writeStandardError("\(output)spacebound: Spring made \(made) classes on the JVM\n") }
    guard made > 0 else { return nil }
    keep = true
    return directory
}

/// The helper that runs on the JVM, from its source. Spring's enhancer is not
/// public, but has had this form since 5.0.
private let springClassMaker = #"""
    import java.io.File;
    import java.io.IOException;
    import java.io.InputStream;
    import java.io.UncheckedIOException;
    import java.lang.reflect.AnnotatedElement;
    import java.lang.reflect.Executable;
    import java.lang.reflect.Field;
    import java.lang.reflect.Method;
    import java.lang.reflect.Modifier;
    import java.lang.reflect.Parameter;
    import java.nio.charset.StandardCharsets;
    import java.nio.file.Files;
    import java.nio.file.Path;
    import java.util.ArrayList;
    import java.util.LinkedHashMap;
    import java.util.LinkedHashSet;
    import java.util.List;
    import java.util.Map;
    import java.util.Set;
    import java.util.TreeMap;
    import java.util.TreeSet;
    import java.util.jar.JarFile;
    import java.util.regex.Pattern;
    import java.util.stream.Stream;
    import javax.tools.ToolProvider;
    import org.springframework.aop.framework.ProxyFactory;
    import org.springframework.aop.scope.ScopedProxyFactoryBean;
    import org.springframework.aop.target.EmptyTargetSource;
    import org.springframework.asm.ClassReader;
    import org.springframework.asm.ClassVisitor;
    import org.springframework.asm.MethodVisitor;
    import org.springframework.asm.Opcodes;
    import org.springframework.asm.SpringAsmInfo;
    import org.springframework.asm.Type;
    import org.springframework.beans.factory.annotation.Lookup;
    import org.springframework.beans.factory.support.CglibSubclassingInstantiationStrategy;
    import org.springframework.beans.factory.support.DefaultListableBeanFactory;
    import org.springframework.beans.factory.support.LookupOverride;
    import org.springframework.beans.factory.support.RootBeanDefinition;
    import org.springframework.cglib.core.AbstractClassGenerator;
    import org.springframework.cglib.core.ReflectUtils;
    import org.springframework.context.annotation.Bean;
    import org.springframework.context.annotation.Configuration;
    import org.springframework.context.annotation.Import;
    import org.springframework.context.annotation.Lazy;
    import org.springframework.context.annotation.Scope;
    import org.springframework.context.annotation.ScopedProxyMode;
    import org.springframework.core.annotation.AnnotatedElementUtils;
    import org.springframework.core.annotation.AnnotationUtils;
    import org.springframework.stereotype.Component;

    class SpringClassMaker {
        static final TreeSet<String> names = new TreeSet<>();

        /** Which request of Spring gets which class, for the naming policy of the program. */
        static final Map<String, String> made = new TreeMap<>();

        static final ClassLoader loader = SpringClassMaker.class.getClassLoader().getParent();

        /** Whether a class outside Spring's framework uses aspects, or turns on something that may. */
        static boolean usesAspects;

        static final Pattern ASPECTS = Pattern.compile(
            "org/springframework/aop/|org/aopalliance/|org/aspectj/lang/|Lorg/springframework/[a-z/]+/Enable");

        /** Classes without annotations are not loaded. */
        static void add(String file, InputStream in) throws IOException {
            if (!file.endsWith(".class") || file.contains("-")) {
                return;
            }
            String text = new String(in.readAllBytes(), StandardCharsets.ISO_8859_1);
            if (!usesAspects && (!file.startsWith("org/springframework/") || file.startsWith("org/springframework/boot/"))
                && !file.startsWith("org/aopalliance/") && !file.startsWith("org/aspectj/")) {
                usesAspects = ASPECTS.matcher(text).find();
            }
            if (text.contains("RuntimeVisible")) {
                names.add(file.substring(0, file.length() - ".class".length()).replace('/', '.'));
            }
        }

        static void find(File input) throws IOException {
            if (input.isDirectory()) {
                Path root = input.toPath();
                List<Path> files = new ArrayList<>();
                try (Stream<Path> all = Files.walk(root)) {
                    all.filter(Files::isRegularFile).forEach(files::add);
                }
                for (Path file : files) {
                    try (InputStream in = Files.newInputStream(file)) {
                        add(root.relativize(file).toString().replace(File.separatorChar, '/'), in);
                    }
                }
                return;
            }
            try (JarFile jar = new JarFile(input)) {
                for (var entry : (Iterable<java.util.jar.JarEntry>) jar.stream()::iterator) {
                    try (InputStream in = jar.getInputStream(entry)) {
                        add(entry.getName(), in);
                    }
                }
            }
        }

        static Object field(Class<?> owner, String name, Object from) throws ReflectiveOperationException {
            var field = owner.getDeclaredField(name);
            field.setAccessible(true);
            return field.get(from);
        }

        /** Must give the same text as `request` in the naming policy below. */
        static String request() throws ReflectiveOperationException {
            var generator = AbstractClassGenerator.getCurrent();
            Object source = field(AbstractClassGenerator.class, "source", generator);
            var name = source.getClass().getDeclaredField("name");
            name.setAccessible(true);
            Object key = field(AbstractClassGenerator.class, "key", generator);
            return name.get(source) + " " + String.valueOf(key).replaceFirst("filter=.*?, callbackTypes=", "callbackTypes=");
        }

        interface Making {
            void run() throws Throwable;
        }

        /** What fails here fails on the JVM too, if the program gets that far. */
        static void attempt(Class<?> type, Making making) {
            try {
                making.run();
            } catch (Throwable e) {
                Throwable cause = e;
                while (cause.getCause() != null) {
                    cause = cause.getCause();
                }
                System.out.println("no subclass of " + type.getName() + ": " + cause);
            }
        }

        /** Whether a class has or inherits a `@Bean` method that is not static. */
        static boolean hasInstanceBeanMethods(Class<?> type) {
            if (type == null) {
                return false;
            }
            for (Method method : type.getDeclaredMethods()) {
                if (!Modifier.isStatic(method.getModifiers()) && AnnotatedElementUtils.isAnnotated(method, Bean.class)) {
                    return true;
                }
            }
            for (Class<?> parent : type.getInterfaces()) {
                if (hasInstanceBeanMethods(parent)) {
                    return true;
                }
            }
            return hasInstanceBeanMethods(type.getSuperclass());
        }

        static boolean canHaveSubclass(Class<?> type) {
            return !type.isInterface() && !type.isPrimitive() && !type.isArray() && !type.isEnum()
                && !Modifier.isFinal(type.getModifiers()) && type != Object.class
                && type.getClassLoader() == loader;
        }

        /** The proxy that an aspect or `@Lazy` asks for. */
        static void proxy(Class<?> type, boolean isStatic) {
            attempt(type, () -> {
                ProxyFactory factory = new ProxyFactory();
                factory.setProxyTargetClass(true);
                factory.setTargetSource(EmptyTargetSource.forClass(type, isStatic));
                factory.getProxyClass(loader);
            });
        }

        static void scopedProxy(Class<?> type) {
            attempt(type, () -> {
                DefaultListableBeanFactory beans = new DefaultListableBeanFactory();
                beans.setBeanClassLoader(loader);
                beans.registerBeanDefinition("target", new RootBeanDefinition(type));
                ScopedProxyFactoryBean factory = new ScopedProxyFactoryBean();
                factory.setTargetBeanName("target");
                factory.setBeanFactory(beans);
            });
        }

        static boolean isScoped(AnnotatedElement element) {
            Scope scope = AnnotatedElementUtils.findMergedAnnotation(element, Scope.class);
            return scope != null && scope.proxyMode() == ScopedProxyMode.TARGET_CLASS;
        }

        static boolean isLazy(AnnotatedElement element) {
            Lazy lazy = AnnotatedElementUtils.findMergedAnnotation(element, Lazy.class);
            return lazy != null && lazy.value();
        }

        /** The classes that the `@Bean` methods of a class create. Their return types can be less specific. */
        static Set<String> createdByMethods(Class<?> type, Set<String> methods) throws IOException {
            Set<String> created = new TreeSet<>();
            if (methods.isEmpty()) {
                return created;
            }
            try (InputStream in = loader.getResourceAsStream(type.getName().replace('.', '/') + ".class")) {
                new ClassReader(in).accept(new ClassVisitor(SpringAsmInfo.ASM_VERSION) {
                    @Override
                    public MethodVisitor visitMethod(int access, String name, String descriptor, String signature, String[] thrown) {
                        if (!methods.contains(name + descriptor)) {
                            return null;
                        }
                        return new MethodVisitor(SpringAsmInfo.ASM_VERSION) {
                            @Override
                            public void visitTypeInsn(int opcode, String operand) {
                                if (opcode == Opcodes.NEW) {
                                    created.add(operand.replace('/', '.'));
                                }
                            }
                        };
                    }
                }, ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
            }
            return created;
        }

        /** The naming policy of the program knows the classes that exist, so it needs no counter. */
        static void writePolicy(Path output, String classPath) throws IOException {
            StringBuilder calls = new StringBuilder();
            StringBuilder parts = new StringBuilder();
            int part = 0;
            int count = 0;
            for (var entry : made.entrySet()) {
                // A method cannot be longer than 64 KB.
                if (count++ % 500 == 0) {
                    parts.append(count == 1 ? "" : "}\n").append("private static void part").append(part).append("() {\n");
                    calls.append("part").append(part++).append("();\n");
                }
                parts.append("NAMES.put(\"").append(entry.getKey()).append("\", \"").append(entry.getValue()).append("\");\n");
            }
            String source = """
                package org.springframework.cglib.core;

                import java.lang.reflect.Field;
                import java.lang.reflect.Method;
                import java.util.ArrayList;
                import java.util.HashMap;
                import java.util.List;
                import java.util.Map;
                import org.springframework.cglib.proxy.CallbackFilter;
                import org.springframework.cglib.proxy.Enhancer;

                public final class SpringNamingPolicy implements NamingPolicy {
                    public static final SpringNamingPolicy INSTANCE = new SpringNamingPolicy();
                    private static final Map<String, String> NAMES = new HashMap<>();

                    static {
                        CALLS
                    }

                    private SpringNamingPolicy() {}

                    @Override
                    public String getClassName(String prefix, String source, Object key, Predicate names) {
                        String request = String.valueOf(key);
                        int filter = request.indexOf("filter=");
                        int types = request.indexOf(", callbackTypes=");
                        if (filter >= 0 && types > filter) {
                            request = request.substring(0, filter) + request.substring(types + 2);
                        }
                        String name = NAMES.get(source + " " + request);
                        if (name == null) {
                            throw new UnsupportedOperationException("--spring-classes made no class for " + source + " " + request);
                        }
                        askFilter(AbstractClassGenerator.getCurrent());
                        return name;
                    }

                    /**
                     * Making the class would ask the filter about each method. The one for aspects then
                     * decides which advice a method gets, while Spring still knows the name of the bean.
                     */
                    private static void askFilter(AbstractClassGenerator<?> generator) {
                        try {
                            if (!(generator instanceof Enhancer) || !(field("filter", generator) instanceof CallbackFilter filter)) {
                                return;
                            }
                            Class<?> type = (Class<?>) field("superclass", generator);
                            List<Method> methods = new ArrayList<>();
                            Enhancer.getMethods(type, (Class<?>[]) field("interfaces", generator), methods);
                            CollectionUtils.filter(methods, new RejectModifierPredicate(Constants.ACC_STATIC));
                            CollectionUtils.filter(methods, new VisibilityPredicate(type, true));
                            CollectionUtils.filter(methods, new DuplicatesPredicate());
                            CollectionUtils.filter(methods, new RejectModifierPredicate(Constants.ACC_FINAL));
                            for (Method method : methods) {
                                filter.accept(method);
                            }
                        }
                        catch (ReflectiveOperationException e) {
                            throw new IllegalStateException(e);
                        }
                    }

                    private static Object field(String name, Object generator) throws ReflectiveOperationException {
                        Field field = Enhancer.class.getDeclaredField(name);
                        field.setAccessible(true);
                        return field.get(generator);
                    }

                    PARTS
                }
                """.replace("CALLS", calls).replace("PARTS", parts.append(count == 0 ? "" : "}\n"));
            Path file = output.resolveSibling("SpringNamingPolicy.java");
            Files.writeString(file, source);
            int status = ToolProvider.getSystemJavaCompiler().run(null, null, null,
                "-proc:none", "--release", "17", "-cp", classPath, "-d", output.toString(), file.toString());
            if (status != 0) {
                throw new IOException("cannot compile " + file);
            }
        }

        public static void main(String[] args) throws Exception {
            Path output = Path.of(args[0]);
            for (int i = 1; i < args.length; i++) {
                find(new File(args[i]));
            }
            ReflectUtils.setGeneratedClassHandler((name, bytes) -> {
                Path file = output.resolve(name.replace('.', '/') + ".class");
                try {
                    made.put(request(), name);
                    Files.createDirectories(file.getParent());
                    Files.write(file, bytes);
                } catch (IOException e) {
                    throw new UncheckedIOException(e);
                } catch (ReflectiveOperationException e) {
                    throw new IllegalStateException(e);
                }
            });
            Class<?> enhancerType = Class.forName("org.springframework.context.annotation.ConfigurationClassEnhancer");
            var constructor = enhancerType.getDeclaredConstructor();
            constructor.setAccessible(true);
            Object enhancer = constructor.newInstance();
            var enhance = enhancerType.getMethod("enhance", Class.class, ClassLoader.class);
            enhance.setAccessible(true);

            // A bean's class, and the class of its object, which is a subclass if
            // Spring implements some of its methods.
            Map<Class<?>, Class<?>> beans = new LinkedHashMap<>();
            Set<Class<?>> plainConfigurations = new LinkedHashSet<>();
            Set<Class<?>> scoped = new LinkedHashSet<>();
            Set<Class<?>> lazy = new LinkedHashSet<>();
            for (String name : names) {
                try {
                    Class<?> type = Class.forName(name, false, loader);
                    Configuration configuration = AnnotatedElementUtils.findMergedAnnotation(type, Configuration.class);
                    boolean component = !type.isAnnotation() && AnnotatedElementUtils.isAnnotated(type, Component.class);
                    if (configuration != null && configuration.proxyBeanMethods() && !type.isInterface()) {
                        beans.put(type, (Class<?>) enhance.invoke(enhancer, type, loader));
                        // Spring 7 uses such a class as it is, older versions its subclass.
                        if (!hasInstanceBeanMethods(type)) {
                            plainConfigurations.add(type);
                        }
                    }
                    Set<Executable> members = new LinkedHashSet<>(List.of(type.getDeclaredConstructors()));
                    RootBeanDefinition definition = new RootBeanDefinition(type);
                    Set<String> beanMethods = new TreeSet<>();
                    for (Method method : type.getDeclaredMethods()) {
                        members.add(method);
                        Lookup lookup = AnnotationUtils.findAnnotation(method, Lookup.class);
                        if (lookup != null) {
                            definition.getMethodOverrides().addOverride(new LookupOverride(method, lookup.value()));
                        }
                        if (AnnotatedElementUtils.isAnnotated(method, Bean.class)) {
                            beanMethods.add(method.getName() + Type.getMethodDescriptor(method));
                            beans.putIfAbsent(method.getReturnType(), method.getReturnType());
                            if (isScoped(method)) {
                                scoped.add(method.getReturnType());
                            }
                        }
                    }
                    if (component) {
                        beans.putIfAbsent(type, type);
                        if (isScoped(type)) {
                            scoped.add(type);
                        }
                    }
                    if (definition.hasMethodOverrides() && canHaveSubclass(type)) {
                        attempt(type, () -> beans.put(type, new CglibSubclassingInstantiationStrategy()
                            .getActualBeanClass(definition, null, new DefaultListableBeanFactory())));
                    }
                    for (String created : createdByMethods(type, beanMethods)) {
                        Class<?> bean = Class.forName(created, false, loader);
                        beans.putIfAbsent(bean, bean);
                    }
                    Import imported = AnnotatedElementUtils.findMergedAnnotation(type, Import.class);
                    for (Class<?> bean : imported == null ? new Class<?>[0] : imported.value()) {
                        beans.putIfAbsent(bean, bean);
                    }
                    for (Field field : type.getDeclaredFields()) {
                        if (isLazy(field)) {
                            lazy.add(field.getType());
                        }
                    }
                    for (Executable member : members) {
                        boolean all = isLazy(member) && !AnnotatedElementUtils.isAnnotated(member, Bean.class);
                        for (Parameter parameter : member.getParameters()) {
                            if (all || isLazy(parameter)) {
                                lazy.add(parameter.getType());
                            }
                        }
                    }
                } catch (LinkageError | ClassNotFoundException | TypeNotPresentException | ArrayStoreException e) {
                    // An optional library is missing, so the program cannot use this class.
                }
            }
            beans.forEach((type, actual) -> {
                if (usesAspects && canHaveSubclass(type) && !Modifier.isAbstract(actual.getModifiers())
                    && !type.getName().startsWith("org.springframework.")) {
                    proxy(actual, true);
                    if (plainConfigurations.contains(type)) {
                        proxy(type, true);
                    }
                }
            });
            for (Class<?> type : scoped) {
                if (canHaveSubclass(type)) {
                    scopedProxy(type);
                }
            }
            for (Class<?> type : lazy) {
                if (canHaveSubclass(type)) {
                    proxy(type, false);
                }
            }
            if (!made.isEmpty()) {
                writePolicy(output, System.getProperty("java.class.path"));
            }
        }
    }
    """#

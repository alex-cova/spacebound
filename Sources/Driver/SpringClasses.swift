import ClassFile
import Foundation

/// Spring makes a subclass of each `@Configuration` class at run time, so that
/// a `@Bean` method that calls another one gets the bean. A native image
/// cannot load new classes. This runs the same code of Spring on the JVM
/// during the build, and returns a directory with the classes it made, or nil
/// if there are none. The JVM initializes the configuration classes, but calls
/// none of their methods and not the program's `main`.
func makeSpringClasses(_ request: BuildRequest) throws -> URL? {
    guard let home = resolveJDKHome(explicit: request.jdkHome) else {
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
        "-cp", request.inputs.joined(separator: ":"),
        directory.appendingPathComponent("SpringClassMaker.java").path, classes.path,
    ] + request.inputs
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
    if request.verbose { fputs("spacebound: Spring made \(made) classes on the JVM\n", stderr) }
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
    import java.nio.charset.StandardCharsets;
    import java.nio.file.Files;
    import java.nio.file.Path;
    import java.util.ArrayList;
    import java.util.List;
    import java.util.TreeSet;
    import java.util.jar.JarFile;
    import java.util.stream.Stream;
    import org.springframework.cglib.core.ReflectUtils;
    import org.springframework.context.annotation.Configuration;
    import org.springframework.core.annotation.AnnotatedElementUtils;

    class SpringClassMaker {
        static final TreeSet<String> names = new TreeSet<>();

        /** Classes without annotations are not loaded. */
        static void add(String file, InputStream in) throws IOException {
            String text = new String(in.readAllBytes(), StandardCharsets.ISO_8859_1);
            if (file.endsWith(".class") && !file.contains("-") && text.contains("RuntimeVisibleAnnotations")) {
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

        public static void main(String[] args) throws Exception {
            Path output = Path.of(args[0]);
            for (int i = 1; i < args.length; i++) {
                find(new File(args[i]));
            }
            ReflectUtils.setGeneratedClassHandler((name, bytes) -> {
                Path file = output.resolve(name.replace('.', '/') + ".class");
                try {
                    Files.createDirectories(file.getParent());
                    Files.write(file, bytes);
                } catch (IOException e) {
                    throw new UncheckedIOException(e);
                }
            });
            ClassLoader loader = SpringClassMaker.class.getClassLoader().getParent();
            Class<?> enhancerType = Class.forName("org.springframework.context.annotation.ConfigurationClassEnhancer");
            var constructor = enhancerType.getDeclaredConstructor();
            constructor.setAccessible(true);
            Object enhancer = constructor.newInstance();
            var enhance = enhancerType.getMethod("enhance", Class.class, ClassLoader.class);
            enhance.setAccessible(true);
            for (String name : names) {
                Class<?> type;
                Configuration configuration;
                try {
                    type = Class.forName(name, false, loader);
                    configuration = AnnotatedElementUtils.findMergedAnnotation(type, Configuration.class);
                } catch (LinkageError | ClassNotFoundException e) {
                    continue;
                }
                if (configuration != null && configuration.proxyBeanMethods() && !type.isInterface()) {
                    enhance.invoke(enhancer, type, loader);
                }
            }
        }
    }
    """#

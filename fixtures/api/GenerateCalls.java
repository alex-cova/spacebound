import java.io.IOException;
import java.io.PrintWriter;
import java.lang.reflect.Constructor;
import java.lang.reflect.Executable;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.Set;

/**
 * Writes programs that call the public methods and constructors of classes of the JDK with sample values, and print
 * what comes back. Usage: GenerateCalls SAMPLES GROUP OUT [SKIPPED], where SAMPLES has the values and the classes of
 * each group, and SKIPPED the numbers of calls to leave out. There ">5" is the first call after 5 that is not left out.
 *
 * <p>The choice of values is random, but the same each time.
 */
public class GenerateCalls {
    private static final int CALLS = 6;

    private final Map<Class<?>, List<String>> samples = new LinkedHashMap<>();
    /** Those of the group alone. */
    private final Map<Class<?>, List<String>> own = new LinkedHashMap<>();
    private final List<Class<?>> classes = new ArrayList<>();
    private final Set<String> avoided = new HashSet<>();
    /** Values for all parameters of the members with a name, where those for their types would say little. */
    private final Map<String, List<String>> arguments = new LinkedHashMap<>();
    private final Set<Integer> skipped = new HashSet<>();
    private int number;

    public static void main(String[] args) throws Exception {
        GenerateCalls generator = new GenerateCalls();
        generator.read(Path.of(args[0]), args[1]);
        if (args.length > 3) {
            for (String line : Files.readAllLines(Path.of(args[3]))) {
                if (line.startsWith(">")) {
                    int next = Integer.parseInt(line.substring(1)) + 1;
                    while (generator.skipped.contains(next)) {
                        next++;
                    }
                    generator.skipped.add(next);
                } else {
                    generator.skipped.add(Integer.valueOf(line));
                }
            }
        }
        generator.write(Path.of(args[2]));
    }

    private static Class<?> type(String name) throws ClassNotFoundException {
        return switch (name) {
            case "boolean" -> boolean.class;
            case "byte" -> byte.class;
            case "char" -> char.class;
            case "short" -> short.class;
            case "int" -> int.class;
            case "long" -> long.class;
            case "float" -> float.class;
            case "double" -> double.class;
            default -> name.endsWith("[]") ? type(name.substring(0, name.length() - 2)).arrayType() : Class.forName(name);
        };
    }

    private void read(Path file, String group) throws Exception {
        String section = "";
        for (String line : Files.readAllLines(file)) {
            if (line.isBlank() || line.startsWith("#")) {
                continue;
            }
            if (line.startsWith("[")) {
                section = line.substring(1, line.length() - 1);
            } else if (section.equals("samples")) {
                int equals = line.indexOf(" = ");
                samples.computeIfAbsent(type(line.substring(0, equals)), key -> new ArrayList<>())
                        .addAll(Arrays.asList(line.substring(equals + 3).split(" \\| ")));
            } else if (section.equals(group + " samples")) {
                int equals = line.indexOf(" = ");
                own.put(type(line.substring(0, equals)), Arrays.asList(line.substring(equals + 3).split(" \\| ")));
            } else if (section.equals(group + " arguments")) {
                int equals = line.indexOf(" = ");
                arguments.put(line.substring(0, equals), Arrays.asList(line.substring(equals + 3).split(" \\| ")));
            } else if (section.equals("avoid") || section.equals(group + " avoid")) {
                avoided.add(line.strip());
            } else if (section.equals(group)) {
                for (String name : line.strip().split("\\s+")) {
                    classes.add(Class.forName(name));
                }
            }
        }
        samples.putAll(own);
        if (classes.isEmpty()) {
            throw new IllegalArgumentException("no classes in the group " + group);
        }
    }

    private void write(Path out) throws IOException {
        Files.createDirectories(out);
        List<String> parts = new ArrayList<>();
        for (Class<?> type : classes) {
            String part = "Calls_" + type.getName().replace('.', '_').replace('$', '_');
            parts.add(part);
            try (PrintWriter writer = new PrintWriter(Files.newBufferedWriter(out.resolve(part + ".java")))) {
                writeClass(writer, part, type);
            }
        }
        try (PrintWriter writer = new PrintWriter(Files.newBufferedWriter(out.resolve("Calls.java")))) {
            writer.println("public class Calls {\n    public static void main(String[] args) {");
            for (String part : parts) {
                writer.println("        " + part + ".run();");
            }
            writer.println("        Show.end();\n    }\n}");
        }
    }

    private static boolean isUsable(Class<?> type) {
        Class<?> element = type;
        while (element.isArray()) {
            element = element.getComponentType();
        }
        for (Class<?> each = element; each != null; each = each.getDeclaringClass()) {
            if (!each.isPrimitive() && !Modifier.isPublic(each.getModifiers())) {
                return false;
            }
        }
        return true;
    }

    private void writeClass(PrintWriter writer, String part, Class<?> type) {
        List<Executable> members = new ArrayList<>();
        if (!Modifier.isAbstract(type.getModifiers())) {
            members.addAll(Arrays.asList(type.getConstructors()));
        }
        for (Method method : type.getDeclaredMethods()) {
            // The compiler of the JDK adds public methods for those of a superclass that is not public.
            if (Modifier.isPublic(method.getModifiers())
                    && (!method.isSynthetic() || isInherited(type.getSuperclass(), method))) {
                members.add(method);
            }
        }
        members.removeIf(member -> avoided.contains(type.getName() + "." + member.getName())
                || avoided.contains("*." + member.getName())
                || !Arrays.stream(member.getParameterTypes()).allMatch(GenerateCalls::isUsable));
        members.sort(Comparator.comparing(Executable::getName).thenComparing(Executable::toString));

        writer.println("@SuppressWarnings({\"unchecked\", \"rawtypes\", \"deprecation\", \"removal\"})\nfinal class " + part + " {");
        List<String> names = new ArrayList<>();
        for (Executable member : members) {
            int first = number;
            List<String> calls = calls(type, member);
            if (calls.isEmpty()) {
                System.err.println("no samples for " + member);
                continue;
            }
            String name = "m" + first;
            names.add(name);
            writer.println("    private static void " + name + "() {\n        Show.member(\"" + member.toString().replace("\"", "") + "\");");
            calls.forEach(writer::println);
            writer.println("    }\n");
        }
        writer.println("    static void run() {");
        for (String name : names) {
            writer.println("        " + name + "();");
        }
        writer.println("    }\n}");
    }

    private static boolean isInherited(Class<?> parent, Method method) {
        if (parent == null || Modifier.isPublic(parent.getModifiers())) {
            return false;
        }
        for (Method each : parent.getDeclaredMethods()) {
            if (each.getName().equals(method.getName()) && each.getReturnType() == method.getReturnType()
                    && Arrays.equals(each.getParameterTypes(), method.getParameterTypes())) {
                return true;
            }
        }
        return isInherited(parent.getSuperclass(), method);
    }

    private List<String> calls(Class<?> type, Executable member) {
        Random random = new Random((type.getName() + member).hashCode());
        Class<?>[] parameters = member.getParameterTypes();
        boolean isStatic = member instanceof Constructor || Modifier.isStatic(member.getModifiers());
        boolean isVoid = member instanceof Method method && method.getReturnType() == void.class;
        List<String> receivers = isStatic ? List.of("") : samplesOf(type);
        List<List<String>> values = new ArrayList<>();
        for (Class<?> parameter : parameters) {
            values.add(arguments.getOrDefault(member.getName(), samplesOf(parameter)));
        }
        if (receivers.isEmpty() || values.stream().anyMatch(List::isEmpty)) {
            return List.of();
        }
        long combinations = receivers.size();
        for (List<String> each : values) {
            combinations = Math.min(1000, combinations * each.size());
        }
        Set<String> made = new HashSet<>();
        List<String> calls = new ArrayList<>();
        // A group with samples of its own has few classes, so each object has its turn.
        long wanted = Math.min(own.isEmpty() ? CALLS : Math.max(CALLS, receivers.size()), combinations);
        for (int attempt = 0; made.size() < wanted && attempt < 50; attempt++) {
            StringBuilder arguments = new StringBuilder();
            for (int i = 0; i < parameters.length; i++) {
                List<String> choices = values.get(i);
                arguments.append(i == 0 ? "" : ", ").append('(').append(parameters[i].getCanonicalName()).append(") ")
                        .append('(').append(choices.get(random.nextInt(choices.size()))).append(')');
            }
            // Go through the receivers in order, so that each has its turn.
            String receiver = receivers.get(isStatic ? 0 : attempt % receivers.size());
            String owner = type.getCanonicalName();
            String call;
            if (member instanceof Constructor) {
                call = "new " + owner + "(" + arguments + ")";
            } else if (isStatic) {
                call = owner + "." + member.getName() + "(" + arguments + ")";
            } else if (isVoid) {
                call = "it." + member.getName() + "(" + arguments + ")";
            } else {
                call = "((" + owner + ") " + receiver + ")." + member.getName() + "(" + arguments + ")";
            }
            if (!made.add(receiver + call)) {
                continue;
            }
            int id = number++;
            if (skipped.contains(id)) {
                continue;
            }
            String body = isStatic && isVoid ? call + "; Show.value(" + id + ", \"\");"
                    : isVoid ? owner + " it = (" + owner + ") " + receiver + "; " + call + "; Show.value(" + id + ", it);"
                    : "Show.value(" + id + ", " + call + ");";
            calls.add("        try { " + body + " } catch (Throwable e) { Show.error(" + id + ", e); }");
        }
        return calls;
    }

    /** Expressions for a type: its own samples and those of its subtypes, or calls of its constructors. */
    private List<String> samplesOf(Class<?> type) {
        List<String> found = new ArrayList<>(samples.getOrDefault(type, List.of()));
        if (found.isEmpty() && !type.isPrimitive()) {
            samples.forEach((each, values) -> {
                if (type.isAssignableFrom(each)) {
                    found.addAll(values);
                }
            });
        }
        if (found.isEmpty() && type.isEnum()) {
            for (Object constant : type.getEnumConstants()) {
                found.add(type.getCanonicalName() + "." + ((Enum<?>) constant).name());
            }
        }
        if (found.isEmpty() && !type.isArray() && !Modifier.isAbstract(type.getModifiers())) {
            for (Constructor<?> constructor : type.getConstructors()) {
                StringBuilder text = new StringBuilder("new " + type.getCanonicalName() + "(");
                boolean isComplete = true;
                for (Class<?> parameter : constructor.getParameterTypes()) {
                    List<String> values = samples.getOrDefault(parameter, List.of());
                    isComplete &= !values.isEmpty();
                    if (isComplete) {
                        text.append(text.charAt(text.length() - 1) == '(' ? "" : ", ").append('(')
                                .append(parameter.getCanonicalName()).append(") ").append(values.get(0));
                    }
                }
                if (isComplete) {
                    found.add(text.append(')').toString());
                }
            }
        }
        return found;
    }
}

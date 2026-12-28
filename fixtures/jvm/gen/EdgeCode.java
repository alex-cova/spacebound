import java.nio.file.Files;
import java.nio.file.Path;
import java.util.function.IntFunction;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import javax.tools.ToolProvider;

/** Writes and compiles a program at the edges of what javac and class files allow. */
public class EdgeCode {
    static String each(int count, String separator, IntFunction<String> text) {
        return IntStream.range(0, count).mapToObj(text).collect(Collectors.joining(separator));
    }

    public static void main(String[] args) throws Exception {
        Path out = Path.of(args[0]);
        String wide = "a".repeat(120) + "." + "b".repeat(120) + "." + "c".repeat(120), leaf = "Long" + "Name".repeat(20);
        StringBuilder s = new StringBuilder("import java.lang.annotation.*;\nimport java.util.*;\nimport java.util.function.*;\n");
        s.append(each(100, "\n", i -> "interface I" + i + " { default int i" + i + "() { return " + i + "; } }"));
        s.append("\nclass Many implements ").append(each(100, ", ", i -> "I" + i)).append(" { }\nclass Deep0 { int d() { return 0; } }\n");
        s.append(each(119, "\n", i -> "class Deep" + (i + 1) + " extends Deep" + i + " { int d() { return super.d() + " + i + "; } }"));
        s.append("\nenum Big { ").append(each(1500, ", ", i -> "E" + i)).append(" }\n");
        s.append("class Fields { ").append(each(700, " ", i -> "int f" + i + " = " + i + ";"));
        s.append(" int sum() { return ").append(each(700, " + ", i -> "f" + i)).append("; } }\n");
        s.append("class Statics { ").append(each(800, " ", i -> "static String s" + i + " = \"s\" + " + i + ";")).append(" }\n");
        s.append("class Methods { ").append(each(1200, " ", i -> "int m" + i + "(int x) { return x + " + i + "; }")).append(" }\n");
        s.append("record Row(").append(each(200, ", ", i -> "int r" + i)).append(") { }\n");
        s.append("sealed interface Shape permits ").append(each(150, ", ", i -> "S" + i)).append(" { }\n");
        s.append(each(150, "\n", i -> "record S" + i + "(int v) implements Shape { }"));
        s.append("\npublic class Edges {\n    static int number(int x) { return switch (x) { ");
        s.append(each(3000, " ", i -> "case " + i * 7 + " -> " + i + ";")).append(" default -> -1; }; }\n");
        s.append("    static int text(String x) { return switch (x) { ").append(each(1500, " ", i -> "case \"k" + i + "\" -> " + i + ";"));
        s.append(" default -> -1; }; }\n    static int constant(Big x) { return switch (x) { ");
        s.append(each(1500, " ", i -> "case E" + i + " -> " + i * 2 + ";")).append(" }; }\n");
        s.append("    static int shape(Shape x) { return switch (x) { ").append(each(150, " ", i -> "case S" + i + "(int v) -> v + " + i + ";"));
        s.append(" }; }\n    static long locals(int n) { ").append(each(400, " ", i -> "long l" + i + " = n + " + i + ";"));
        s.append(" return ").append(each(400, " + ", i -> "l" + i)).append("; }\n");
        s.append("    static final int[] TABLE = {").append(each(7000, ", ", i -> "" + i * i)).append("};\n");
        s.append("    static final String TEXT = \"").append("abcdefghi\\u00e9".repeat(5000)).append("\";\n");
        s.append("    static int nested(int x) { ").append(each(40, " ", i -> "for (int i" + i + " = 0; i" + i + " < 1; i" + i + "++) { try {"));
        s.append(" x++; ").append(each(40, " ", i -> i < 6 ? "} finally { x++; } }" : "} catch (RuntimeException e) { x++; } }")).append(" return x; }\n");
        s.append("    static String joined(").append(each(120, ", ", i -> "int a" + i)).append(") { return \"\" + ");
        s.append(each(120, " + \"-\" + ", i -> "a" + i)).append("; }\n    static int sum(").append(each(255, ", ", i -> "int a" + i));
        s.append(") { return ").append(each(255, " + ", i -> "a" + i)).append("; }\n");
        s.append("""
                static int depth(int n) { return n == 0 ? 0 : 1 + depth(n - 1); }
                static void print(String name, Object o) { System.out.println(name + " " + o); }

                public static void main(String[] args) throws Exception {
                    Object many = new Many();
                    int sum = 0;
                    MANY
                    print("interfaces", sum);
                    print("superclasses", new Deep119().d() + " " + (((Object) new Deep119()) instanceof Deep0));
                    print("enum", Big.values().length + " " + Big.valueOf("E1234").ordinal() + " " + EnumSet.allOf(Big.class).size()
                        + " " + new EnumMap<Big, Integer>(Map.of(Big.E1400, 1)) + EnumSet.complementOf(EnumSet.range(Big.E3, Big.E1499)));
                    print("members", new Fields().sum() + " " + Statics.s0 + Statics.s799 + " " + new Methods().m1199(1));
                    print("record", new Row(ROW).hashCode() + " " + new Row(ROW).equals(new Row(ROW)) + " " + new Row(ROW).toString().length());
                    print("switch", number(7 * 2999) + " " + number(5) + " " + text("k1499") + " " + text("x") + " " + constant(Big.E1499)
                        + " " + shape(new S149(1)));
                    print("values", locals(1) + " " + TABLE[6999] + " " + TABLE.length + " " + TEXT.length() + " " + TEXT.hashCode());
                    print("nested", nested(1) + " " + depth(3000));
                    print("arguments", sum(SUM) + " " + joined(JOINED));
                    int[][][][][][][][][][] dimensions = new int[1][1][1][1][1][1][1][1][1][2];
                    print("dimensions", dimensions[0][0][0][0][0][0][0][0][0].length + " " + dimensions.getClass().getName());
                    LONG one = new LONG();
                    Object same = one;
                    print("names", LONG.class.getName().length() + " " + LONG.Inner.class.getName().length() + " " + one.self(new LONG[] {one}).equals(same)
                        + " " + (same instanceof LONG) + " " + Class.forName(new LONG[0].getClass().getName()).getComponentType().getSimpleName().length());
                    try {
                        same = "x";
                        ((LONG) same).self(null);
                    } catch (ClassCastException e) {
                        print("cast", e.getMessage().length());
                    }
                    Function<Integer, Integer> chain = x -> x;
                    for (int i = 0; i < 1000; i++) chain = chain.andThen(x -> x + 1);
                    print("chain", chain.apply(0));
                }
            }
            """.replace("MANY", each(100, " ", i -> "sum += ((I" + i + ") many).i" + i + "();"))
            .replace("ROW", each(200, ", ", i -> "" + i)).replace("SUM", each(255, ", ", i -> "" + i))
            .replace("JOINED", each(120, ", ", i -> "" + i)).replace("LONG", wide + "." + leaf));
        Path sources = Files.createTempDirectory("edges"), directory = Files.createDirectories(sources.resolve(wide.replace('.', '/')));
        Files.writeString(sources.resolve("Edges.java"), s);
        Files.writeString(directory.resolve(leaf + ".java"), "package " + wide + ";\npublic class " + leaf + " {\n    public static class Inner { }\n"
            + "    public " + leaf + " self(" + leaf + "[] a) { return a[0]; }\n}\n");
        int status = ToolProvider.getSystemJavaCompiler().run(null, null, null, "-d", out.toString(),
            sources.resolve("Edges.java").toString(), directory.resolve(leaf + ".java").toString());
        if (status != 0) throw new AssertionError("javac: " + status);
    }
}

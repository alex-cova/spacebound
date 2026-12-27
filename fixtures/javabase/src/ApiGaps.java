import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.invoke.VarHandle;
import java.nio.ByteOrder;
import java.util.Arrays;
import java.util.Iterator;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Public API gaps in String, builders, Pattern, MethodHandles loops and dynamic byte views. */
public class ApiGaps {
    static int step(int i, int n) {
        return i + 1;
    }

    static int stepOne(int i) {
        return i + 1;
    }

    static boolean pred(int i, int n) {
        return i < n;
    }

    static Iterator<Integer> toIterator(List<Integer> values) {
        return values.iterator();
    }

    static int sum(int total, Object value) {
        return total + (Integer) value;
    }

    public static void main(String[] args) throws Throwable {
        String text = "abc";
        System.out.println("const=" + text.describeConstable() + " "
                + text.describeConstable().get().getClass().getName() + " "
                + text.resolveConstantDesc(MethodHandles.lookup()));
        System.out.println("classToken=" + (String.class.hashCode() != 0) + " "
                + String.class.equals(String.class) + " " + String.class.equals(Integer.class));
        Comparable<String> comparable = "abc";
        System.out.println("compare=" + comparable.compareTo("abd"));
        String legacy = new String(new byte[] {'A', 'B'}, 1);
        System.out.println("legacy=" + (int) legacy.charAt(0) + " " + (int) legacy.charAt(1));
        System.out.println("latin1=" + new String(new byte[] {'A', 'B'}, 0));

        StringBuffer buffer = new StringBuffer("ab");
        System.out.println("buffer=" + buffer.compareTo(new StringBuffer("ab")) + " " + buffer.reverse()
                + " " + buffer.codePointAt(0) + " " + buffer.chars().count() + " " + buffer.codePoints().count());
        Appendable appendable = buffer;
        System.out.println("appendable=" + appendable.append('!') + " " + appendable.getClass().getName());
        StringBuilder builder = new StringBuilder("xy");
        builder.repeat(120, 2);
        builder.insert(0, 'z');
        System.out.println("builder=" + builder + " " + builder.reverse());
        Appendable other = new StringBuilder();
        System.out.println("appendable2=" + other.append("a").append('b') + " " + other.getClass().getName());

        Pattern pattern = Pattern.compile("(?<x>a)(b)?");
        System.out.println("pattern=" + Arrays.toString(pattern.split("1a2a3", 2)) + " "
                + pattern.namedGroups() + " " + pattern.asPredicate().test("zab") + " "
                + pattern.asMatchPredicate().test("ab") + " " + pattern.splitAsStream("x1y2").toList());
        Matcher matcher = pattern.matcher("ab");
        System.out.println("matcher=" + matcher.results().count() + " "
                + matcher.replaceAll(result -> "[" + result.group("x") + "]") + " "
                + pattern.matcher("caa").replaceAll(result -> result.group("x").toUpperCase()));

        MethodHandles.Lookup lookup = MethodHandles.lookup();
        MethodHandle stepHandle = lookup.findStatic(
                ApiGaps.class, "step", MethodType.methodType(int.class, int.class, int.class));
        MethodHandle predHandle = lookup.findStatic(
                ApiGaps.class, "pred", MethodType.methodType(boolean.class, int.class, int.class));
        MethodHandle loop = MethodHandles.loop(new MethodHandle[] {
            MethodHandles.constant(int.class, 0), stepHandle, predHandle, MethodHandles.identity(int.class)
        });
        System.out.println("loop=" + loop.type() + " " + loop.invoke(5));
        MethodHandle stepOnly = MethodHandles.lookup().findStatic(
                ApiGaps.class, "stepOne", MethodType.methodType(int.class, int.class));
        MethodHandle loop2 = MethodHandles.loop(new MethodHandle[] {
            MethodHandles.constant(int.class, 0), stepOnly, predHandle, null
        });
        System.out.println("loop2=" + loop2.type() + " " + loop2.invoke(4));
        MethodHandle iter = lookup.findStatic(ApiGaps.class, "toIterator",
                MethodType.methodType(Iterator.class, List.class));
        MethodHandle body = lookup.findStatic(ApiGaps.class, "sum",
                MethodType.methodType(int.class, int.class, Object.class));
        MethodHandle iterated = MethodHandles.iteratedLoop(iter, MethodHandles.constant(int.class, 0), body);
        System.out.println("iterated=" + iterated.type() + " " + iterated.invoke(List.of(1, 2, 3)));
        MethodHandle listIter = lookup.findVirtual(List.class, "iterator",
                MethodType.methodType(Iterator.class));
        MethodHandle nullIter = MethodHandles.iteratedLoop(listIter, null, body);
        System.out.println("iterated2=" + nullIter.type() + " " + nullIter.invoke(List.of(2, 3)));
        MethodHandle iterable = MethodHandles.iteratedLoop(null, MethodHandles.constant(int.class, 0), body);
        System.out.println("iterated3=" + iterable.type() + " " + iterable.invoke((Iterable<Integer>) List.of(4, 5)));

        Class<?> viewClass = System.nanoTime() >= 0 ? int[].class : long[].class;
        ByteOrder order = System.nanoTime() >= 0 ? ByteOrder.LITTLE_ENDIAN : ByteOrder.BIG_ENDIAN;
        VarHandle ints = MethodHandles.byteArrayViewVarHandle(viewClass, order);
        byte[] bytes = new byte[8];
        ints.set(bytes, 0, 0x01020304);
        System.out.println("bytes=" + Arrays.toString(bytes) + " int=" + (int) ints.get(bytes, 0));
    }
}

import java.lang.reflect.Constructor;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;

/** Calls by reflection: every type of value, few and many of them, and every kind of method. */
public class ReflectCalls {
    interface Shape {
        double area(double scale);

        default String describe(String prefix, int digits) {
            return prefix + " " + digits + " " + area(digits);
        }

        static String kind(char c) {
            return "shape " + c;
        }
    }

    static class Square implements Shape {
        final double side;

        Square(double side) {
            this.side = side;
        }

        @Override
        public double area(double scale) {
            return side * side * scale;
        }

        private float half(float f) {
            return f / 2;
        }

        final long sum(int a, long b) {
            return a + b;
        }

        @Override
        public String toString() {
            return "Square " + side;
        }
    }

    static class Big extends Square {
        Big(Double side, int times) {
            super(side * times);
        }

        @Override
        public double area(double scale) {
            return -super.area(scale);
        }
    }

    abstract static class Closed {
        Closed() {
        }

        abstract int value();
    }

    enum Color { RED, GREEN }

    static class Worker extends Thread {
        final int number;

        Worker(int number) {
            super("worker " + number);
            this.number = number;
        }
    }

    static class Late {
        static {
            System.out.println("Late starts");
        }

        Late(int value) {
            System.out.println("Late " + value);
        }

        static void touch() {
            System.out.println("touched");
        }
    }

    static class Broken {
        static final int VALUE = Integer.parseInt("none");

        static int value() {
            return VALUE;
        }
    }

    record Point(int x, float y, String... names) {
    }

    static boolean flip(boolean b) {
        return !b;
    }

    static byte lower(byte b) {
        return (byte) (b - 1);
    }

    static short lower(short s) {
        return (short) (s - 1);
    }

    static char next(char c) {
        return (char) (c + 1);
    }

    static int negate(int i) {
        return -i;
    }

    static float third(float f) {
        return f / 3;
    }

    static int[] range(int n) {
        int[] all = new int[n];
        Arrays.setAll(all, i -> i);
        return all;
    }

    static void fail(String text) throws Exception {
        throw new java.io.IOException(text);
    }

    static String all(Object... values) {
        return values == null ? "null" : values.length + " " + Arrays.toString(values);
    }

    static String many5(byte a0, long a1, char a2, float a3, short a4) {
        return a0 + " " + a1 + " " + (int) a2 + " " + a3 + " " + a4;
    }

    static String many9(byte a0, long a1, char a2, float a3, short a4, double a5, boolean a6, int a7, String a8) {
        return a0 + " " + a1 + " " + (int) a2 + " " + a3 + " " + a4 + " " + a5 + " " + a6 + " " + a7 + " " + a8;
    }

    static String many14(byte a0, long a1, char a2, float a3, short a4, double a5, boolean a6, int a7, String a8, byte a9, long a10, char a11, float a12, short a13) {
        return a0 + " " + a1 + " " + (int) a2 + " " + a3 + " " + a4 + " " + a5 + " " + a6 + " " + a7 + " " + a8 + " " + a9 + " " + a10 + " " + (int) a11 + " " + a12 + " " + a13;
    }

    static String many20(byte a0, long a1, char a2, float a3, short a4, double a5, boolean a6, int a7, String a8, byte a9, long a10, char a11, float a12, short a13, double a14, boolean a15, int a16, String a17, byte a18, long a19) {
        return a0 + " " + a1 + " " + (int) a2 + " " + a3 + " " + a4 + " " + a5 + " " + a6 + " " + a7 + " " + a8 + " " + a9 + " " + a10 + " " + (int) a11 + " " + a12 + " " + a13 + " " + a14 + " " + a15 + " " + a16 + " " + a17 + " " + a18 + " " + a19;
    }

    static String many70(byte a0, long a1, char a2, float a3, short a4, double a5, boolean a6, int a7, String a8, byte a9, long a10, char a11, float a12, short a13, double a14, boolean a15, int a16, String a17, byte a18, long a19, char a20, float a21, short a22, double a23, boolean a24, int a25, String a26, byte a27, long a28, char a29, float a30, short a31, double a32, boolean a33, int a34, String a35, byte a36, long a37, char a38, float a39, short a40, double a41, boolean a42, int a43, String a44, byte a45, long a46, char a47, float a48, short a49, double a50, boolean a51, int a52, String a53, byte a54, long a55, char a56, float a57, short a58, double a59, boolean a60, int a61, String a62, byte a63, long a64, char a65, float a66, short a67, double a68, boolean a69) {
        return a0 + " " + a1 + " " + (int) a2 + " " + a3 + " " + a4 + " " + a5 + " " + a6 + " " + a7 + " " + a8 + " " + a9 + " " + a10 + " " + (int) a11 + " " + a12 + " " + a13 + " " + a14 + " " + a15 + " " + a16 + " " + a17 + " " + a18 + " " + a19 + " " + (int) a20 + " " + a21 + " " + a22 + " " + a23 + " " + a24 + " " + a25 + " " + a26 + " " + a27 + " " + a28 + " " + (int) a29 + " " + a30 + " " + a31 + " " + a32 + " " + a33 + " " + a34 + " " + a35 + " " + a36 + " " + a37 + " " + (int) a38 + " " + a39 + " " + a40 + " " + a41 + " " + a42 + " " + a43 + " " + a44 + " " + a45 + " " + a46 + " " + (int) a47 + " " + a48 + " " + a49 + " " + a50 + " " + a51 + " " + a52 + " " + a53 + " " + a54 + " " + a55 + " " + (int) a56 + " " + a57 + " " + a58 + " " + a59 + " " + a60 + " " + a61 + " " + a62 + " " + a63 + " " + a64 + " " + (int) a65 + " " + a66 + " " + a67 + " " + a68 + " " + a69;
    }

    static String many150(byte a0, long a1, char a2, float a3, short a4, double a5, boolean a6, int a7, String a8, byte a9, long a10, char a11, float a12, short a13, double a14, boolean a15, int a16, String a17, byte a18, long a19, char a20, float a21, short a22, double a23, boolean a24, int a25, String a26, byte a27, long a28, char a29, float a30, short a31, double a32, boolean a33, int a34, String a35, byte a36, long a37, char a38, float a39, short a40, double a41, boolean a42, int a43, String a44, byte a45, long a46, char a47, float a48, short a49, double a50, boolean a51, int a52, String a53, byte a54, long a55, char a56, float a57, short a58, double a59, boolean a60, int a61, String a62, byte a63, long a64, char a65, float a66, short a67, double a68, boolean a69, int a70, String a71, byte a72, long a73, char a74, float a75, short a76, double a77, boolean a78, int a79, String a80, byte a81, long a82, char a83, float a84, short a85, double a86, boolean a87, int a88, String a89, byte a90, long a91, char a92, float a93, short a94, double a95, boolean a96, int a97, String a98, byte a99, long a100, char a101, float a102, short a103, double a104, boolean a105, int a106, String a107, byte a108, long a109, char a110, float a111, short a112, double a113, boolean a114, int a115, String a116, byte a117, long a118, char a119, float a120, short a121, double a122, boolean a123, int a124, String a125, byte a126, long a127, char a128, float a129, short a130, double a131, boolean a132, int a133, String a134, byte a135, long a136, char a137, float a138, short a139, double a140, boolean a141, int a142, String a143, byte a144, long a145, char a146, float a147, short a148, double a149) {
        return a0 + " " + a1 + " " + (int) a2 + " " + a3 + " " + a4 + " " + a5 + " " + a6 + " " + a7 + " " + a8 + " " + a9 + " " + a10 + " " + (int) a11 + " " + a12 + " " + a13 + " " + a14 + " " + a15 + " " + a16 + " " + a17 + " " + a18 + " " + a19 + " " + (int) a20 + " " + a21 + " " + a22 + " " + a23 + " " + a24 + " " + a25 + " " + a26 + " " + a27 + " " + a28 + " " + (int) a29 + " " + a30 + " " + a31 + " " + a32 + " " + a33 + " " + a34 + " " + a35 + " " + a36 + " " + a37 + " " + (int) a38 + " " + a39 + " " + a40 + " " + a41 + " " + a42 + " " + a43 + " " + a44 + " " + a45 + " " + a46 + " " + (int) a47 + " " + a48 + " " + a49 + " " + a50 + " " + a51 + " " + a52 + " " + a53 + " " + a54 + " " + a55 + " " + (int) a56 + " " + a57 + " " + a58 + " " + a59 + " " + a60 + " " + a61 + " " + a62 + " " + a63 + " " + a64 + " " + (int) a65 + " " + a66 + " " + a67 + " " + a68 + " " + a69 + " " + a70 + " " + a71 + " " + a72 + " " + a73 + " " + (int) a74 + " " + a75 + " " + a76 + " " + a77 + " " + a78 + " " + a79 + " " + a80 + " " + a81 + " " + a82 + " " + (int) a83 + " " + a84 + " " + a85 + " " + a86 + " " + a87 + " " + a88 + " " + a89 + " " + a90 + " " + a91 + " " + (int) a92 + " " + a93 + " " + a94 + " " + a95 + " " + a96 + " " + a97 + " " + a98 + " " + a99 + " " + a100 + " " + (int) a101 + " " + a102 + " " + a103 + " " + a104 + " " + a105 + " " + a106 + " " + a107 + " " + a108 + " " + a109 + " " + (int) a110 + " " + a111 + " " + a112 + " " + a113 + " " + a114 + " " + a115 + " " + a116 + " " + a117 + " " + a118 + " " + (int) a119 + " " + a120 + " " + a121 + " " + a122 + " " + a123 + " " + a124 + " " + a125 + " " + a126 + " " + a127 + " " + (int) a128 + " " + a129 + " " + a130 + " " + a131 + " " + a132 + " " + a133 + " " + a134 + " " + a135 + " " + a136 + " " + (int) a137 + " " + a138 + " " + a139 + " " + a140 + " " + a141 + " " + a142 + " " + a143 + " " + a144 + " " + a145 + " " + (int) a146 + " " + a147 + " " + a148 + " " + a149;
    }

    static class Wide {
        final String text;

        Wide(byte a0, long a1, char a2, float a3, short a4, double a5, boolean a6, int a7, String a8, byte a9, long a10, char a11, float a12, short a13, double a14, boolean a15, int a16, String a17) {
            text = a0 + " " + a1 + " " + (int) a2 + " " + a3 + " " + a4 + " " + a5 + " " + a6 + " " + a7 + " " + a8 + " " + a9 + " " + a10 + " " + (int) a11 + " " + a12 + " " + a13 + " " + a14 + " " + a15 + " " + a16 + " " + a17;
        }

        String more(byte a0, long a1, char a2, float a3, short a4, double a5, boolean a6, int a7, String a8, byte a9, long a10) {
            return text.length() + " " + a0 + " " + a1 + " " + (int) a2 + " " + a3 + " " + a4 + " " + a5 + " " + a6 + " " + a7 + " " + a8 + " " + a9 + " " + a10;
        }
    }

    static Object value(Class<?> type, int i) {
        if (type == byte.class) return (byte) (i * 7 - 100);
        if (type == long.class) return i * 1_000_000_007L * (i % 2 == 0 ? 1 : -1);
        if (type == char.class) return (char) (60000 + i);
        if (type == float.class) return i * -1.5f;
        if (type == short.class) return (short) (-300 * i);
        if (type == double.class) return i / 3.0;
        if (type == boolean.class) return i % 4 < 2;
        if (type == int.class) return -i * 1_000_003;
        return i % 5 == 0 ? null : "text" + i;
    }

    static Object[] values(Class<?>[] types) {
        Object[] values = new Object[types.length];
        for (int i = 0; i < types.length; i++) {
            values[i] = value(types[i], i);
        }
        return values;
    }

    static int parameters(Method many) {
        return Integer.parseInt(many.getName().substring("many".length()));
    }

    static Method method(Class<?> owner, String name, Class<?>... types) throws Exception {
        Method found = owner.getDeclaredMethod(name, types);
        found.setAccessible(true);
        return found;
    }

    static void call(Method method, Object self, Object... values) {
        String text = method.getDeclaringClass().getSimpleName() + "." + method.getName() + ": ";
        try {
            Object result = method.invoke(self, values);
            text += result instanceof int[] a ? Arrays.toString(a)
                    : result == null ? "null" : result.getClass().getSimpleName() + " " + result;
        } catch (InvocationTargetException e) {
            text += "threw " + e.getCause();
        } catch (Throwable e) {
            text += e.getClass().getName() + (e.getMessage() == null ? "" : " " + e.getMessage());
        }
        System.out.println(text);
    }

    static Object make(Class<?> owner, Object... values) {
        Constructor<?> made = owner.getDeclaredConstructors()[0];
        made.setAccessible(true);
        try {
            return made.newInstance(values);
        } catch (InvocationTargetException e) {
            return "threw " + e.getCause();
        } catch (Throwable e) {
            return e.getClass().getName() + (e.getMessage() == null ? "" : " " + e.getMessage());
        }
    }

    public static void main(String[] args) throws Exception {
        List<Method> many = new ArrayList<>(List.of(ReflectCalls.class.getDeclaredMethods()));
        many.removeIf(m -> !m.getName().startsWith("many"));
        many.sort(Comparator.comparingInt(ReflectCalls::parameters));
        Class<?>[] pattern = List.of(many.get(1).getParameterTypes()).toArray(new Class<?>[0]);
        for (Method m : many) {
            Class<?>[] types = new Class<?>[parameters(m)];
            Arrays.setAll(types, i -> pattern[i % pattern.length]);
            call(m, null, values(types));
        }
        Constructor<?> wide = Wide.class.getDeclaredConstructors()[0];
        Wide made = (Wide) wide.newInstance(values(wide.getParameterTypes()));
        System.out.println(made.text);
        for (Method m : Wide.class.getDeclaredMethods()) {
            call(m, made, values(m.getParameterTypes()));
        }

        call(method(ReflectCalls.class, "flip", boolean.class), null, true);
        call(method(ReflectCalls.class, "lower", byte.class), null, Byte.MIN_VALUE);
        call(method(ReflectCalls.class, "lower", short.class), null, (byte) -4);
        call(method(ReflectCalls.class, "next", char.class), null, 'y');
        call(method(ReflectCalls.class, "negate", int.class), null, 'a');
        call(method(ReflectCalls.class, "negate", int.class), null, 5L);
        call(method(ReflectCalls.class, "third", float.class), null, 7);
        call(method(ReflectCalls.class, "range", int.class), null, 4);
        call(method(ReflectCalls.class, "range", int.class), null);
        call(method(ReflectCalls.class, "range", int.class), null, 1, 2);
        call(method(ReflectCalls.class, "range", int.class), null, -1);
        call(method(ReflectCalls.class, "fail", String.class), null, "on purpose");
        call(method(ReflectCalls.class, "fail", String.class), null, 'c');
        call(method(ReflectCalls.class, "all", Object[].class), null, (Object) new Object[] {1, "two"});
        call(method(ReflectCalls.class, "all", Object[].class), null, (Object) new String[] {"a"});
        call(method(ReflectCalls.class, "all", Object[].class), null, (Object) new int[2]);

        Square square = new Square(3);
        System.out.println(square.describe("directly", 1) + new Big(1.5, 2).describe(" and", 2));
        Object big = make(Big.class, 2.0, 5);
        System.out.println(big);
        Method area = method(Shape.class, "area", double.class);
        Method describe = method(Shape.class, "describe", String.class, int.class);
        Shape proxy = (Shape) Proxy.newProxyInstance(Shape.class.getClassLoader(), new Class<?>[] {Shape.class},
                (InvocationHandler) (self, m, values) -> m.getName().equals("area") ? (Object) 12.5 : Arrays.toString(values));
        Shape lambda = scale -> scale + 1;
        for (Object shape : new Object[] {square, big, proxy, lambda, "no shape"}) {
            call(area, shape, 2);
            call(describe, shape, "is", 3);
        }
        call(method(Shape.class, "kind", char.class), null, 'k');
        call(method(Square.class, "area", double.class), big, 1.0);
        call(method(Square.class, "half", float.class), big, 5f);
        call(method(Square.class, "sum", int.class, long.class), big, -5, 7);
        call(method(Big.class, "area", double.class), square, 1.0);
        call(method(Object.class, "toString"), square);
        call(method(Object.class, "hashCode"), "text");
        call(method(Object.class, "equals", Object.class), 7, 7);

        System.out.println(make(Closed.class));
        System.out.println(make(Color.class, "BLUE", 2));
        System.out.println(make(Big.class, 1, 2));
        System.out.println(make(Big.class, 1.0));
        System.out.println(make(Big.class, null, 2));
        Worker worker = (Worker) make(Worker.class, 8);
        System.out.println(worker.getName() + " " + worker.number + " " + worker.getState());
        Point point = (Point) make(Point.class, 1, 2, new String[] {"p"});
        System.out.println(point.x() + " " + point.y() + " " + point.names()[0]);
        for (var part : Point.class.getRecordComponents()) {
            Object value = part.getAccessor().invoke(point);
            System.out.println(part.getName() + " " + (value instanceof String[] s ? s[0] : value));
        }

        System.out.println(make(Late.class, "wrong"));
        make(Late.class, 3);
        call(method(Late.class, "touch"), null);
        call(method(Broken.class, "value"), null);
        System.out.println(Modifier.toString(area.getModifiers()));
    }
}
